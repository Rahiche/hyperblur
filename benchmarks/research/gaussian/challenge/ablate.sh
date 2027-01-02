#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONPATH=.. PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
a=$1
out=$2
obj=$a/temp
mkdir -p "$a/trial/current"
cp "$a/run.dylib" "$a/trial/"
cp "$obj/experiment.cpp" "$a/trial/"
patch -s -d "$a/trial" -p0 < fixed.patch
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -DNDEBUG -Wall -Wextra -I"$obj" -I../../../../native/cpu/include -I../../../../native/cpu/src -I"$PWD" -fPIC -DDEEP -dynamiclib "$a/trial/experiment.cpp" "$obj"/{hyperblur,area,area_simd,precision}.o -o "$a/trial/current/run.dylib"
for seed in 37013 55464; do
    "$py" ablate.py "$a" "$seed" | gzip -n > "$out/fixed_$seed.csv.gz"
done
"$py" ablate.py "$a" quality > "$out/quality_fixed.csv"
"$py" ablate.py "$a" profile | gzip -n > "$out/stages.csv.gz"
