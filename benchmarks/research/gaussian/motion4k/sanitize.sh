#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
o=$1/controls/temp
clang++ -std=c++17 -O2 -g -mcpu=native -ffp-contract=off -I"$o" -fsanitize=address,undefined -fno-sanitize-recover=all verify.cpp cascade.cpp "$o"/{area,area_simd}.cpp -o "$2/verify"
"$2/verify"
