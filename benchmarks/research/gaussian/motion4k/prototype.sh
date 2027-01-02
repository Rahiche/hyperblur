#!/bin/bash
# Standalone build, with no benchmark frameworks or downloads.
set -euo pipefail
cd "$(dirname "$0")"
s=../../../../native/cpu/src
mkdir -p "${1:?absolute scratch path}"
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -I"$s" -dynamiclib cascade.cpp "$s"/{area,area_simd}.cpp -o "$1/cascade.dylib"
