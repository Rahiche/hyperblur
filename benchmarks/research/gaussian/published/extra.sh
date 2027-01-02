#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$1
out=$2
py=${PYTHON:-python3}
export PYTHONPATH=../challenge:.. PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 OMP_NUM_THREADS=1
if [[ ! -f "$d/blender/downsampled_gaussian_blur.cc" ]]; then
    mkdir -p "$d/blender"
    curl --retry 2 -fsSL https://raw.githubusercontent.com/blender/blender/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc -o "$d/blender/downsampled_gaussian_blur.cc"
fi
"$py" ../../../cpu/photos/blender/build.py "$d/blender" --source "$d/blender/downsampled_gaussian_blur.cc"
# Compose a separate sliding DCT build with the same optimized Gaussian
# point evaluator used by the conventional HyperBlur recheck.
sed -n '/double sourcePoint(/,/^}/p' ../challenge/correction.h > "$d/exact.inc"
sed -e 's@// The intermediate is@#include "recheck.h"\
    // The intermediate is@' \
    -e 's@uint32_t v = pack(a\[n \* u + j\]);@uint32_t v = recheck(x, i + u, j, a[n * u + j]);@' \
    -e '/this->passes(x, y, /i\
        this->initCheck();
' rivals.cpp > "$d/extra.cpp"
clang++ -std=c++17 -I. -I"$d" -O3 -mcpu=native -ffp-contract=off -dynamiclib "$d/extra.cpp" -framework Accelerate -o "$d/extra.dylib"
for seed in 2791 7633; do
    "$py" extra.py "$d" "$seed" > "$out/extra_$seed.csv"
done
"$py" extra.py "$d" score > "$out/quality_extra.csv"
