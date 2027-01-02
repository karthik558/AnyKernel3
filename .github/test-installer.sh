#!/bin/sh
# Run from the repository root with busybox ash .github/test-installer.sh.
# Load only function definitions. Never run recovery setup or access partitions.
set -e
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp anykernel.sh "$work/"
sed -n '/^ui_print() {/,/^find_slot() {/p; /^do_devicecheck() {/,/^do_levelcheck() {/p' \
  META-INF/com/google/android/update-binary |
  sed '/^find_slot()/d; /^do_levelcheck()/d; s| /system| ./system|g;
       s| /mnt/system| ./mnt/system|g; s| /proc/mounts| mounts|g;
       s| /dev/block/| ./dev/block/|g; s| /tmp/ak3-| ./ak3-|g; s/\[ -b /[ -f /' > "$work/checks"
sed '/^setup_ak;$/d' tools/ak3-core.sh > "$work/core"
sed -n '/^check_tree_image() {/,/^}/p' anykernel.sh > "$work/trees"
cd "$work"
OUTFD=3
exec 3>ui
. ./checks
. ./core
. ./trees

reject() {
  if ( "$@" ); then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
}

getprop() { echo "$device_id"; }
for device_id in sweet sweetin; do do_devicecheck; done
device_id=other
reject do_devicecheck
mkdir -p system/system system_root/system
reject do_versioncheck
for propfile in system_root/system/build.prop system/system/build.prop; do
  echo "ro.build.version.release=18" >"$propfile"
  do_versioncheck
  rm "$propfile"
done
for version in 14 14.0 14.0.1 15 15.1 16 16.0 16.1 17 17.0.0 17.0.1 18 19.2 20.1.2; do
  echo "ro.build.version.release=$version" >system/build.prop
  do_versioncheck
done
for version in 13 13.0 13.9.9 0 '16x0' '18-beta' '18.0.1.2' ''; do
  echo "ro.build.version.release=$version" >system/build.prop
  reject do_versioncheck
done

# Simulate the sideload mount namespace with regular files only.
(
  AK_SIDELOAD=1
  mkdir -p dev/block/mapper mnt/system
  find_slot() { echo "$expected_slot"; }
  mount() {
    echo "$*" >>calls
    [ "$2:$4" = "$fs:$opts" ] || return 1
    [ "$5" = "./dev/block/mapper/system$expected_slot" ] || return 1
    cp rom.prop "$6/build.prop"
  }
  umount() {
    echo "umount $1" >>calls
    [ "$fault" != unmount ] || return 1
    rm "$1/build.prop"
  }
  echo "ro.build.version.release=17" >mnt/system/build.prop
  echo "dm-1 ./mnt/system erofs ro 0 0" >mounts
  do_versioncheck
  [ ! -e calls ]
  echo "tmpfs ./system tmpfs rw 0 0" >mounts
  echo "ro.build.version.release=17" >system/build.prop
  reject do_versioncheck
  for expected_slot in '' _a _b; do
    touch "dev/block/mapper/system$expected_slot"
    for fs in ext4 erofs; do
      opts=ro
      [ "$fs" != ext4 ] || opts=ro,noload
      echo "ro.build.version.release=14" >rom.prop
      : >calls
      do_versioncheck
      grep -q '^umount ' calls
      echo "ro.build.version.release=13" >rom.prop
      reject do_versioncheck
      : >rom.prop
      reject do_versioncheck
    done
  done
  echo "ro.build.version.release=16" >rom.prop
  fs=unknown
  reject do_versioncheck
  fs=erofs
  fault=unmount
  reject do_versioncheck
  fault=
  expected_slot=invalid
  reject do_versioncheck
)

# Closed ranges and explicit lists remain available to AK3 callers.
sed -i 's/^supported.versions=.*/supported.versions=16 - 17/' anykernel.sh
echo "ro.build.version.release=17" >system/build.prop
do_versioncheck
echo "ro.build.version.release=18" >system/build.prop
reject do_versioncheck
sed -i 's/^supported.versions=.*/supported.versions=16, 18/' anykernel.sh
do_versioncheck
echo "ro.build.version.release=17" >system/build.prop
reject do_versioncheck

printf '\327\267\253\036\000\000\000\040' >overlay
head -c 24 /dev/zero >>overlay
check_tree_image overlay d7b7ab1e
reject check_tree_image overlay d00dfeed
echo x >>overlay
reject check_tree_image overlay d7b7ab1e

# The recovery BusyBox supplies fsync. Simulate storage faults here.
fsync() {
  case "$fault" in
    flush) return 1;;
    data) printf x | dd of="$1" conv=notrunc 2>/dev/null;;
    padding) printf x | dd of="$1" seek=6 bs=1 conv=notrunc 2>/dev/null;;
  esac
}
printf 'abc' >image
printf 'old data' >partition
write_image image partition partition
{ cat image; head -c 5 /dev/zero; } >expected
cmp expected partition
reject write_image overlay partition partition
cmp expected partition
for fault in flush data padding; do
  reject write_image image partition partition
done
unset fault
reject write_image image /dev/full partition 2>/dev/null
: >image
reject check_image_size image partition

# Reproduce a short output left behind by a failed compressor.
mkdir tools
cat >tools/magiskboot <<'END'
#!/bin/sh
printf partial > "$3"
exit 1
END
chmod +x tools/magiskboot
printf raw >original
cp original kernel
(
  gzip() { printf partial; return 1; }
  reject repack_kernel gzip
)
cmp original kernel
(
  gzip() {
    if [ "$1" = -9c ]; then echo wrong | command gzip -c; else command gzip "$@"; fi
  }
  reject repack_kernel gzip
)
cmp original kernel
repack_kernel gzip
gzip -dc kernel | cmp - original

# A successful unpack must return the actual staged components.
mkdir split_img
cp kernel split_img/kernel
printf tree >split_img/dtb
cat >tools/magiskboot <<'END'
#!/bin/sh
[ "$1 $2" = "unpack -n" ] || exit 1
cp ../split_img/kernel ../split_img/dtb .
echo ramdisk >ramdisk.cpio
case "$fault" in
  kernel|dtb) echo bad >"$fault";;
  ramdisk) : >ramdisk.cpio;;
  unpack) exit 1;;
esac
END
verify_repacked_boot
export fault
for fault in kernel dtb ramdisk unpack; do
  reject verify_repacked_boot
  rm -rf verify-boot
done
unset fault

# Exercise the paired write path with regular files and simulated flags.
block=boot-device
dtbo_block=dtbo-device
blockdev() {
  echo "$*" >>flags
  case "$1" in
    --getro) echo 1;;
    --setrw) [ "$fault:$2" != "readonly:$dtbo_block" ];;
    --setro) return 0;;
    *) return 1;;
  esac
}
sync() { [ "$fault" != sync ]; }
fsync() {
  echo "$1" >>writes
  if [ "$fault" = "$1" ] && [ ! -f injected ]; then
    touch injected
    printf broken >"$1"
    return 1
  fi
  return 0
}
printf 'old boot' >boot.img
printf 'old dtbo' >old-overlay
printf 'new boot' >boot-new.img
printf 'new dtbo' >dtbo.img
reset_pair() {
  rm -f injected
  : >writes
  : >flags
  cp boot.img "$block"
  cp old-overlay "$dtbo_block"
}
for fault in readonly boot-device dtbo-device sync; do
  reset_pair
  reject flash_sweet_pair
  cmp boot.img "$block"
  cmp old-overlay "$dtbo_block"
  [ "$(grep -c '^--setro ' flags)" = 2 ]
  case "$fault" in
    readonly) [ ! -s writes ];;
    boot-device) [ "$(wc -l <writes)" = 2 ];;
    *) [ "$(wc -l <writes)" = 4 ];;
  esac
done
unset fault
reset_pair
( dtbo_block=$block; reject flash_sweet_pair )
[ ! -s writes ]
flash_sweet_pair
cmp boot-new.img "$block"
cmp dtbo.img "$dtbo_block"
[ "$(wc -l <writes)" = 2 ]
[ "$(grep -c '^--setro ' flags)" = 2 ]
echo "Installer checks passed"
