#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "${1:?new build directory}"
b=$(cd "$1" && pwd)
a=$b/controls
bash ../challenge/build.sh "$a"
cp "$a/temp/experiment.cpp" "$a/temp/spline.h" ../challenge/pairs.h "$b/"
patch -s -d "$b" -p0 < refine.patch
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -Wall -Wextra -I"$a/temp" -I. -I../challenge -I../../../../native/cpu/include -I../../../../native/cpu/src -fPIC -DDEEP -dynamiclib "$b/experiment.cpp" "$a/temp"/{hyperblur,area,area_simd,precision}.o -o "$b/run.dylib"
bash rivals.sh "$b"
