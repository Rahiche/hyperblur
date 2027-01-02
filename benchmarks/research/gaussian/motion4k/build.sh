#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "$2"
o="$1/controls/temp"
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -I"$o" -dynamiclib cascade.cpp "$o"/{area,area_simd}.o -o "$2/cascade.dylib"
