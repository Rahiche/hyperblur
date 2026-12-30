#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/scale
xcrun clang++ "$@" -std=c++17 -O3 -mcpu=native -ffp-contract=fast -Wall -Wextra \
 -framework Accelerate -framework ImageIO -framework CoreGraphics -framework CoreFoundation \
 benchmarks/cpu/scroll.cpp -o build/scale/cpu-scroll
build/scale/cpu-scroll
