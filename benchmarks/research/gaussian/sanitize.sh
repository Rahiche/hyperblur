#!/bin/bash
set -eu
cd "$(dirname "$0")"
d=${1:?pass a temporary build directory}
opts=(-UDEEP -UINDEXED)
if [[ "${DEEP:-0}" == 1 ]]; then opts+=(-DDEEP); fi
if [[ "${INDEXED:-0}" == 1 ]]; then opts+=(-DINDEXED); fi
clang++ "${opts[@]}" -O1 -g -ffp-contract=off -mcpu=native -std=c++17 -fsanitize=address,undefined -fno-sanitize-recover=all -I"$d" -I../../../native/cpu/include -I../../../native/cpu/src "$d"/{hyperblur,precision,area,area_simd}.cpp experiment.cpp sanitize.cpp -o "$d/sanitize"
"$d/sanitize"
