#!/bin/bash
set -eu
export TMPDIR="$PWD/"
url=$(python3 -B -c 'import json;print(json.load(open("magick-info.json"))["urls"]["stable"]["url"])')
sum=$(python3 -B -c 'import json;print(json.load(open("magick-info.json"))["urls"]["stable"]["checksum"])')
curl -fsSL --retry 1 "$url" -o im.tar.xz || curl -fsSL "https://imagemagick.org/archive/releases/${url##*/}" -o im.tar.xz
echo "$sum  im.tar.xz" | shasum -a 256 -c -
mkdir im
tar -xf im.tar.xz -C im --strip-components=1
cd im
./configure --prefix="$PWD/local" --disable-openmp --enable-shared --disable-static --without-modules --without-utilities --without-perl --without-x --without-magick-plus-plus --without-jpeg --without-tiff --without-png --without-heic --without-raw --without-webp --without-openexr --without-gslib --without-lcms --without-freetype --without-fontconfig --without-pango --without-dps --without-xml --without-jp2 --without-bzlib --without-zstd --without-lzma --without-rsvg --without-gvc --without-fftw --without-wmf --without-djvu --without-jxl --without-openjp2 --disable-opencl --with-quantum-depth=16 --enable-hdri CFLAGS="-O3 -mcpu=native" > ../configure.log 2>&1
make -j5 MagickWand/libMagickWand-7.Q16HDRI.la > ../make.log 2>&1
