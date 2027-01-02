#!/bin/sh
set -eu
cd "$(dirname "$0")"
xcrun clang++ -O3 -std=c++17 -mcpu=native -Wall -Wextra -ffp-contract=fast \
  -framework Accelerate -framework ImageIO -framework CoreGraphics -framework CoreFoundation \
  blur_cpu.cpp -o blur_cpu
