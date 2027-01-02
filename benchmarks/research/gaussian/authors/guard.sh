#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
b=$1
t=$2
o=$b/controls/temp
d=$t/guard
"${PYTHON:-python3}" generate.py "$b" "$d"
if [[ ${3:-} == planar || ${3:-} == boost || ${3:-} == normalized || ${3:-} == edge ]]; then
  "${PYTHON:-python3}" planar.py "$d" "$t/planar"
  d="$t/planar"
  if [[ ${3:-} == boost || ${3:-} == normalized || ${3:-} == edge ]]; then
    "${PYTHON:-python3}" boost.py "$d" "$t/boost"
    d="$t/boost"
    if [[ ${3:-} == normalized || ${3:-} == edge ]]; then
      "${PYTHON:-python3}" normalized.py "$d" "$t/normalized"
      d="$t/normalized"
      if [[ ${3:-} == edge ]]; then
        "${PYTHON:-python3}" edge.py "$d" "$t/edge"
        d="$t/edge"
      fi
    fi
  fi
fi
clang++ -std=c++17 -O3 -ffp-contract=off -mcpu=native -DNDEBUG -DDEEP -Wall -Wextra -I"$b" -I. -I../published -I../challenge -I"$o" -I../../../../native/cpu/include -I../../../../native/cpu/src -dynamiclib "$d/experiment.cpp" "$o"/{hyperblur,area,area_simd,precision}.o -o "$d/run.dylib"
