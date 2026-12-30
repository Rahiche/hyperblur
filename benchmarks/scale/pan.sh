#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/scale
xcrun -sdk macosx metal -std=metal3.2 -c benchmarks/scale/pan.metal -o build/scale/pan.air
xcrun -sdk macosx metallib build/scale/pan.air -o build/scale/pan.metallib
xcrun clang++ -std=c++17 -O3 -fobjc-arc -framework Metal -framework Foundation \
  -framework MetalPerformanceShaders -framework ImageIO -framework CoreGraphics \
  benchmarks/scale/pan.mm -o build/scale/pan
build/scale/pan "$@"
