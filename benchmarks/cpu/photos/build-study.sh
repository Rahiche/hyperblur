#!/usr/bin/env bash
# Linux, run from the repository root. Use a fresh directory.
set -euo pipefail
out=${1:?Supply a build directory}
d=benchmarks/cpu/photos
mkdir -p "$out"
cmake -S native/cpu -B "$out/cpu" -G Ninja -DBUILD_SHARED_LIBS=ON \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER=clang \
    -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG -march=native"
cmake --build "$out/cpu"
ctest --test-dir "$out/cpu" --output-on-failure
clang++ -O3 -std=c++17 -march=native -ffp-contract=off -fPIC -shared \
    "$d/normalize.cpp" -o "$out/normalize.so"
python3 "$d/blender/build.py" "$out/blender"
