#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
b=$1
t=$2
o=$b/controls/temp
sed 's/int id = 0; id < 16; id++/int id : {16,18,21,29,32,33,34,35,36,37,43,47,49,51,55,57}/' ../published/sanitize.cpp > "$t/check.cpp"
clang++ -std=c++17 -ffp-contract=off -mcpu=native -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -DDEEP -I. -I"$b" -I"$o" -I../published -I../challenge -I../../../../native/cpu/include -I../../../../native/cpu/src "$o"/{hyperblur,area,area_simd,precision}.cpp "$t/edge/experiment.cpp" ../published/rivals.cpp "$t/check.cpp" -framework Accelerate -o "$t/check"
"$t/check"
