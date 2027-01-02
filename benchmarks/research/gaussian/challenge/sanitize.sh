#!/bin/bash
set -eu
cd "$(dirname "$0")"
d=${1:?build directory}/temp
clang++ -std=c++17 -ffp-contract=off -mcpu=native -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -DDEEP -I. -I"$d" -I../../../../native/cpu/include -I../../../../native/cpu/src "$d"/{hyperblur,area,area_simd,precision,experiment}.cpp check.cpp -o "$d/check"
"$d/check"
