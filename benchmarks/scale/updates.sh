#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/scale
xcrun -sdk macosx metal -std=metal3.2 -c benchmarks/scale/updates.metal -o build/scale/updates.air
xcrun -sdk macosx metallib build/scale/updates.air -o build/scale/updates.metallib
xcrun -sdk macosx metal -std=metal3.2 -DHB_SCROLL_VERTICAL -c benchmarks/scale/updates.metal -o build/scale/vertical.air
xcrun -sdk macosx metallib build/scale/vertical.air -o build/scale/vertical.metallib
xcrun clang++ -std=c++17 -O3 -fobjc-arc -framework Metal -framework Foundation \
  -framework MetalPerformanceShaders -framework ImageIO -framework CoreGraphics \
  benchmarks/scale/updates.mm -o build/scale/updates
build/scale/updates "$@"
