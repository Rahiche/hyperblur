#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "$2"
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -I"$1/controls/temp" -dynamiclib extra.cpp "$1"/controls/temp/{area,area_simd}.o -o "$2/extra.dylib"
