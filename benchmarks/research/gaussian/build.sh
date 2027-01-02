#!/bin/bash
set -eu
cd "$(dirname "$0")"
out=${1:?pass a temporary build directory}
mkdir -p "$out"
native=../../../native/cpu
flags=(-std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -Wall -Wextra -I"$native/include" -I"$native/src" -fPIC)
sed 's/class Precision {/class Precision { friend class Experiment;/' "$native/src/area.h" > "$out/area.h"
for unit in hyperblur area area_simd precision; do
  src="$native/src/$unit.cpp"
  cp "$src" "$out/$unit.cpp"
  clang++ "${flags[@]}" -c "$out/$unit.cpp" -o "$out/$unit.o"
done
# One implementation of all native functions. Add the research-only class as
# a friend in the temporary header, so we can share the exact plan tables.
opts=()
if [[ "${INDEXED:-0}" == 1 ]]; then opts+=(-DINDEXED); else opts+=(-UINDEXED); fi
if [[ "${DEEP:-0}" == 1 ]]; then opts+=(-DDEEP); fi
clang++ "${opts[@]}" -I"$out" "${flags[@]}" -dynamiclib experiment.cpp "$out"/{hyperblur,area,area_simd,precision}.o -o "$out/run.dylib"
