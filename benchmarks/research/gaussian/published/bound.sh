#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$1
obj=$d/controls/temp
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -I"$d" -I"$obj" -I. -I../challenge -I../../../../native/cpu/include -I../../../../native/cpu/src -DDEEP coefficients.cpp "$obj"/{hyperblur,area,area_simd,precision}.o -o "$d/coefficients"
"$d/coefficients" | gzip -n > "$2/coefficients.csv.gz"
"${PYTHON:-python3}" bound.py "$2/coefficients.csv.gz" > "$2/bound.csv"
