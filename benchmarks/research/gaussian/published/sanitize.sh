#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$1
o=$d/controls/temp
clang++ -std=c++17 -ffp-contract=off -mcpu=native -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -DDEEP -I. -I"$d" -I"$o" -I../challenge -I../../../../native/cpu/include -I../../../../native/cpu/src "$o"/{hyperblur,area,area_simd,precision}.cpp "$d/experiment.cpp" rivals.cpp sanitize.cpp -framework Accelerate -o "$d/check"
"$d/check"
