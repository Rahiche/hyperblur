#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
o="$2/controls/temp"
p=/opt/homebrew/opt
clang -std=c11 -O3 -mcpu=native -fblocks -I"$p/freetype/include/freetype2" -I"$1/libass-0.17.4/libass" -c assplanes.c -o "$3/planes.o"
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -I"$o" -I"$p/freetype/include/freetype2" -I"$1/libass-0.17.4/libass" -dynamiclib fair.cpp "$3/planes.o" "$o/area_simd.o" "$p/libass/lib/libass.a" -Wl,-dead_strip -L/opt/homebrew/lib -lfreetype -lharfbuzz -lfribidi -lunibreak -liconv -framework ApplicationServices -o "$3/parallel.dylib"
