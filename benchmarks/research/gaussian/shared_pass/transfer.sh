#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 r=$3
o=$b/controls/temp
"${PYTHON:-python3}" transfer.py "$r"
clang++ -std=c++17 -O3 -ffp-contract=off -mcpu=native -DNDEBUG -DDEEP -Wall -Wextra -I"$t/edge" -I"$b" -I. -I../authors -I../published -I../challenge -I"$o" -I../../../../native/cpu/include -I../../../../native/cpu/src -dynamiclib "$r/upgrade/test.cpp" "$o"/{hyperblur,area,area_simd,precision}.o -o "$r/upgrade/shared.dylib"
ln -sf shared.dylib "$r/upgrade/run.dylib"
