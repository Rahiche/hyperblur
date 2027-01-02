#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "${1:?scratch directory}"
src=../../../../native/cpu/src
clang++ -O3 -std=c++17 -mcpu=native -ffp-contract=off -DNDEBUG -I"$src" -Wall -Wextra -dynamiclib control.cpp direct.cpp "$src"/{area,area_simd}.cpp -o "$1/test.dylib"
