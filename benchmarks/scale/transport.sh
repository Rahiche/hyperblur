#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/scale
xcrun -sdk macosx metal -std=metal3.2 -c benchmarks/scale/transport.metal -o build/scale/transport.air
xcrun -sdk macosx metallib build/scale/transport.air -o build/scale/transport.metallib
xcrun clang++ -std=c++17 -O3 -fobjc-arc -framework Metal -framework Foundation \
  -framework MetalPerformanceShaders -framework ImageIO -framework CoreGraphics \
  benchmarks/scale/transport.mm -o build/scale/transport
build/scale/transport "$@"
