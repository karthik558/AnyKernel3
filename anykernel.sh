### RyZeN Kernel for sweet and sweetin
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=RyZeN by KARTHIK LAL
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=sweet
device.name2=sweetin
supported.versions=16 - 17
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

# Sweet packages contain a kernel and separate DTB and DTBO images.
# Keep the installed ramdisk intact and target boot explicitly.
block=boot;
is_slot_device=auto;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;
no_block_display=1;
verify_boot=1;

. tools/ak3-core.sh;

# Both image headers store the total byte count in big-endian order.
check_tree_image() {
  local header size;
  header=$(hexdump -n 8 -v -e '1/1 "%02x"' "$1");
  size=$(wc -c < "$1");
  [ "$size" -ge 32 ] && [ "$header" = "$2$(printf '%08x' "$size")" ] ||
    abort "Invalid or incomplete $1.";
}

# Restore the normal boot payload before opening any partitions. The
# bundled converter handles the ARM64 filter missing in older recoveries.
restore_kernel() {
  if [ -e kernel.xz ] || [ -e kernel.sha256 ]; then
    [ -s kernel.xz ] && [ -s kernel.sha256 ] && [ -x tools/xz2gz ] ||
      abort "Incomplete XZ kernel package.";
    [ ! -e Image.gz ] && [ ! -e Image.gz.part ] ||
      abort "Conflicting kernel payloads.";
    ui_print "Restoring and verifying kernel...";
    tools/xz2gz < kernel.xz > Image.gz.part &&
      tools/busybox sha256sum -c kernel.sha256 &&
      mv Image.gz.part Image.gz || abort "Kernel conversion or checksum failed.";
    rm -f kernel.xz || abort "Cannot release temporary kernel storage.";
  fi;
}

ui_print "[2/4] Package validation";
restore_kernel;
for file in Image.gz dtb dtbo.img; do
  [ -s "$file" ] || abort "Missing or empty $file.";
done;
for file in zImage zImage-dtb Image Image-dtb dtbo dtbo_flashed; do
  [ ! -e "$file" ] || abort "Conflicting package file: $file";
done;
gzip -t Image.gz || abort "Damaged kernel image.";
check_tree_image dtb d00dfeed;
check_tree_image dtbo.img d7b7ab1e;

dtbo_block=$(find_image_block dtbo) || abort "DTBO partition not found.";
check_image_size dtbo.img "$dtbo_block";
ui_print "Kernel   Image.gz" "Boot     ${block##*/}" "Overlay  ${dtbo_block##*/}";

ui_print " " "[3/4] Boot image";
split_boot;
[ -s "$split_img/kernel" ] && [ -s "$split_img/dtb" ] && [ -s "$split_img/ramdisk.cpio" ] ||
  abort "Missing kernel, ramdisk or boot DTB.";
flash_boot;

ui_print " " "[4/4] Device tree overlay";
ui_print "Writing ${dtbo_block##*/}";
flash_generic dtbo;
sync || abort "Could not sync partition writes.";
