#!/bin/bash
set -eu
cd "$(dirname "$0")"
out=${1:?pass the same scratch directory as the reference build}
mkdir -p "$out"
out=$(cd "$out" && pwd)
INDEXED=0 DEEP=1 bash ../build.sh "$out"
# Private copy of research kernel, with the unchanged DEEP binary as a separate control.
obj=$out/temp
mkdir -p "$obj"
cp "$out"/{area.h,precision.cpp,area.cpp,area_simd.cpp,hyperblur.cpp} "$obj/"
flags=(-std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -Wall -Wextra -I"$obj" -I../../../../native/cpu/include -I../../../../native/cpu/src -fPIC -DDEEP)
cp ../experiment.cpp "$obj/experiment.cpp"
cp ../spline.h "$obj/spline.h"
patch -s -d "$obj" -p0 < changes.patch
for unit in area precision area_simd hyperblur; do
  clang++ "${flags[@]}" -c "$obj/$unit.cpp" -o "$obj/$unit.o"
done
clang++ "${flags[@]}" -I"$PWD" -dynamiclib "$obj/experiment.cpp" "$obj"/{hyperblur,area,area_simd,precision}.o -o "$out/new.dylib"
mkdir -p "$out/current"
mv "$out/new.dylib" "$out/current/run.dylib"
