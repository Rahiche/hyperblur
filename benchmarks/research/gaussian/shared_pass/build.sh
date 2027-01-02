#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 r=$3
mkdir -p "$r"
o=$b/controls/temp
"${PYTHON:-python3}" create.py "$t" "$r"
flags=(-std=c++17 -ffp-contract=off -mcpu=native -DDEEP -Wall -Wextra -I"$t/edge" -I"$b" -I. -I../authors -I../published -I../challenge -I"$o" -I../../../../native/cpu/include -I../../../../native/cpu/src)
if [[ ${4:-} == check ]]; then
  clang++ "${flags[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all "$r/shared.cpp" "$o"/{hyperblur,area,area_simd,precision}.cpp check.cpp -o "$r/check"
  "$r/check"
else
  clang++ "${flags[@]}" -O3 -DNDEBUG -dynamiclib "$r/shared.cpp" "$o"/{hyperblur,area,area_simd,precision}.o -o "$r/shared.dylib"
fi
if [[ ${4:-} == check && -e "$r/upgrade/test.cpp" ]]; then
  clang++ "${flags[@]}" -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -DUPGRADE "$r/upgrade/test.cpp" "$o"/{hyperblur,area,area_simd,precision}.cpp check.cpp -o "$r/check2"
  "$r/check2"
fi
