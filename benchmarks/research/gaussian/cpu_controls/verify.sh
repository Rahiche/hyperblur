#!/bin/bash
set -eu
cd "$(dirname "$0")"
src=../../../../native/cpu/src
mkdir -p "$1"
clang++ -std=c++17 -O2 -mcpu=native -ffp-contract=off -I"$src" -fsanitize=address,undefined -fno-sanitize-recover=all control.cpp direct.cpp verify.cpp "$src"/{area,area_simd}.cpp -o "$1/check"
"$1/check"
