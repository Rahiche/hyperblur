#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 r=$2
mkdir -p "$r"
"${PYTHON:-python3}" predictors.py "$r"
test -f "$t/obj/ready" || bash ../authors/compile.sh "$t"
# Compile the unmodified functions and bind to the same Halide 12 runtime.
clang++ -O3 -DNDEBUG -std=c++17 -mcpu=native -I"$t/SlidingConv" -I"$t/H/include" -I"$t/cvbuild" -I"$t/opencv-4.10.0/include" -I"$t/opencv-4.10.0/modules/core/include" -include-pch "$t/obj/h.pch" -dynamiclib "$r/upstream.cpp" "$t/obj/"*.o "$t/cvbuild/lib/libopencv_core.a" -L"$t/H/lib" -lHalide -Wl,-rpath,"$t/H/lib" -framework Accelerate -lz -o "$r/sliding.dylib"
p=/opt/homebrew/opt
clang -std=c11 -O3 -mcpu=native -I"$p/freetype/include/freetype2" -I"$t/libass-0.17.4/libass" -dynamiclib "$r/precapture.c" "$p/libass/lib/libass.a" -Wl,-dead_strip -L/opt/homebrew/lib -lfreetype -lharfbuzz -lfribidi -lunibreak -liconv -framework ApplicationServices -o "$r/ass14.dylib"
