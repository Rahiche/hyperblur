#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1
mkdir -p "$t/ipol-objects"
for f in gaussian_conv_deriche gaussian_conv_vyv filter_util invert_matrix gaussian_short_conv gaussian_conv_fir erfc_cody inverfc_acklam;do
  clang -O3 -DNDEBUG -mcpu=native -c "$t/ipol/$f.c" -o "$t/ipol-objects/$f.o"
done
cv="$t/opencv-4.10.0/modules"
clang++ -std=c++17 -O3 -DNDEBUG -mcpu=native -I"$cv/core/include" -I"$cv/imgproc/include" -I"$t/cvbuild" -I"$t/ipol" -dynamiclib external.cpp "$t/ipol-objects/"*.o "$t/cvbuild/lib"/libopencv_{imgproc,core}.a -framework Accelerate -lz -o "$t/op.dylib"
