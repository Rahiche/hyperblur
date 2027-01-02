#!/bin/bash
# Apple Silicon. All downloads, source trees and build products stay in scratch.
set -euo pipefail
cd "$(dirname "$0")"
t=$1
test -f /opt/homebrew/opt/libass/lib/libass.a
[[ "$(readlink /opt/homebrew/opt/libass)" == *"/libass/0.17.4"* ]]
fetch() {
    if [[ ! -f "$t/$1.tgz" ]]; then curl -fsSL --retry 2 -o "$t/$1.tgz" "$2"; fi
}
fetch sliding https://codeload.github.com/fukushimalab/SlidingConv/tar.gz/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230
fetch cv https://codeload.github.com/opencv/opencv/tar.gz/refs/tags/4.10.0
fetch halide https://github.com/halide/Halide/releases/download/v12.0.1/Halide-12.0.1-arm-64-osx-5dabcaa9effca1067f907f6c8ea212f3d2b1d99a.tar.gz
fetch ass https://codeload.github.com/libass/libass/tar.gz/refs/tags/0.17.4
fetch ipol https://www.ipol.im/pub/art/2013/87/gaussian_20131215.tgz
(cd "$t" && shasum -a 256 -c -) < dependencies.sha256
if [[ ${2:-} == verify ]]; then exit 0; fi
mkdir -p "$t/SlidingConv" "$t/H" "$t/ipol"
tar xzf "$t/sliding.tgz" -C "$t/SlidingConv" --strip-components 1
tar xzf "$t/halide.tgz" -C "$t/H" --strip-components 1
tar xzf "$t/ipol.tgz" -C "$t/ipol" --strip-components 1
tar xzf "$t/ass.tgz" -C "$t"
tar xzf "$t/cv.tgz" -C "$t"
"${PYTHON:-python3}" -m pip install --disable-pip-version-check --no-cache-dir --target="$t/pkg" cmake==3.31.6
cm="$t/pkg/cmake/data/bin/cmake"
"$cm" -S "$t/opencv-4.10.0" -B "$t/cvbuild" -DBUILD_LIST=core,imgproc -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_opencv_apps=OFF \
    -DWITH_ITT=OFF -DWITH_LAPACK=OFF -DWITH_OPENCL=OFF -DWITH_ADE=OFF -DWITH_IPP=OFF \
    -DWITH_PROTOBUF=OFF -DWITH_OPENEXR=OFF -DWITH_CAROTENE=OFF -DCV_ENABLE_INTRINSICS=ON \
    -DWITH_OPENJPEG=OFF -DBUILD_JAVA=OFF -DWITH_OBSENSOR=OFF
"$cm" --build "$t/cvbuild" --target opencv_imgproc -j3
bash compile.sh "$t"
bash upstream.sh "$t"
bash libass.sh "$t"
