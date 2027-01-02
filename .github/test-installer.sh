#!/bin/sh
# Run from the repository root with busybox ash .github/test-installer.sh.
# Load only function definitions. Never run recovery setup or access partitions.
set -e
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp anykernel.sh "$work/"
sed -n '/^ui_print() {/,/^find_slot() {/p; /^do_devicecheck() {/,/^do_levelcheck() {/p' \
  META-INF/com/google/android/update-binary |
  sed '/^find_slot()/d; /^do_levelcheck()/d; s|/system/build.prop|build.prop|' > "$work/checks"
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
for version in 16 16.0 16.1 17 17.0.0; do
  echo "ro.build.version.release=$version" >build.prop
  do_versioncheck
done
for version in 15 18 17.0.1 116 '16x0' ''; do
  echo "ro.build.version.release=$version" >build.prop
  reject do_versioncheck
done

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
echo "Installer checks passed"
