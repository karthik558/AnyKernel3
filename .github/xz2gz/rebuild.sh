#!/bin/sh
# Build from the directory containing this script on native ARM64 Linux.
# Requires musl-gcc, make, curl, patch, tar and sha256sum.
set -eu
[ "$(uname -m)" = aarch64 ]
src=$(pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
fetch() {
  curl -fsSL "$1" -o "$2"
  echo "$3  $2" | sha256sum -c -
}
base=https://ports.ubuntu.com/ubuntu-ports/pool/main/x/xz-utils
fetch "$base/xz-utils_5.8.3.orig.tar.xz" xz.tar.xz fff1ffcf2b0da84d308a14de513a1aa23d4e9aa3464d17e64b9714bfdd0bbfb6
fetch "$base/xz-utils_5.8.3-1ubuntu0.1.debian.tar.xz" patches.tar.xz 44f27c327b710e6d2215e9b518cf13b0ec3619ae2583cb030dfeb59e999bf982
fetch https://zlib.net/fossils/zlib-1.3.2.tar.gz zlib.tar.gz bb329a0a2cd0274d05519d61c667c062e06990d72e125ee2dfa8de64f0119d16
tar xf xz.tar.xz
tar xf patches.tar.xz
tar xf zlib.tar.gz
export CC=musl-gcc CFLAGS="-Os -ffunction-sections -fdata-sections"
(
  cd xz-5.8.3
  for p in ../debian/patches/LP-2170056_[12].patch; do patch -p1 < "$p"; done
  ./configure --disable-shared --enable-static --disable-threads --disable-encoders \
    --enable-decoders=lzma1,lzma2,arm64 --enable-checks=crc32 --disable-nls \
    --disable-assembler --disable-doc --disable-scripts --disable-xz --disable-xzdec \
    --disable-lzmadec --disable-lzmainfo --disable-lzma-links
  make -C src/liblzma
)
(cd zlib-1.3.2 && ./configure --static && make libz.a)
cp "$src/xz2gz.c" .
xz=xz-5.8.3/src/liblzma
z=zlib-1.3.2
"${CC:-musl-gcc}" -Wall -Wextra -Werror -march=armv8-a -Os -static -s \
  -Wl,--gc-sections -I"$xz/api" -I"$z" xz2gz.c "$xz/.libs/liblzma.a" "$z/libz.a" -o xz2gz
install -m 755 xz2gz "$src/../../tools/xz2gz"
