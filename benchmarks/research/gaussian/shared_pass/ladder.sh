#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 r=$3
o=$b/controls/temp
"${PYTHON:-python3}" ladder.py "$t" "$r"
clang++ -std=c++17 -O3 -ffp-contract=off -mcpu=native -DNDEBUG -DDEEP -Wall -Wextra -I"$t/edge" -I"$b" -I. -I../authors -I../published -I../challenge -I"$o" -I../../../../native/cpu/include -I../../../../native/cpu/src -dynamiclib "$r/ladder/ladder.cpp" "$o"/{hyperblur,area,area_simd,precision}.o -o "$r/ladder/run.dylib"
