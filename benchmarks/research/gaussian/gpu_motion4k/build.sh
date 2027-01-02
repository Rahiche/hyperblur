#!/bin/bash
set -eu
cd "$(dirname "$0")"
: "${D:?Set D to a private build directory}"
mkdir -p "$D"
export TMPDIR="$D" CLANG_MODULE_CACHE_PATH="$D/modules"
xcrun -sdk macosx metal -std=metal3.1 -O3 -c blur.metal -o "$D/gpu.air"
xcrun -sdk macosx metallib "$D/gpu.air" -o "$D/gpu.metallib"
xcrun -sdk macosx clang++ -O3 -std=c++20 -fobjc-arc run.mm -framework Foundation -framework Metal -framework MetalPerformanceShaders -framework ImageIO -framework CoreGraphics -o "$D/run"
