#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/scale
xcrun -sdk macosx metal -std=metal3.2 -c benchmarks/scale/atlas.metal -o build/scale/atlas.air
xcrun -sdk macosx metallib build/scale/atlas.air -o build/scale/atlas.metallib
xcrun clang++ -std=c++17 -O3 -fobjc-arc -framework Metal -framework Foundation \
  -framework MetalPerformanceShaders -framework ImageIO -framework CoreGraphics \
  benchmarks/scale/apple.mm -o build/scale/atlas
build/scale/atlas "$@"
