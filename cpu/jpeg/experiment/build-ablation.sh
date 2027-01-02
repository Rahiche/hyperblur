#!/bin/bash
set -eu
export TMPDIR="$PWD/"
xcrun clang++ -O3 -std=c++17 -mcpu=native -Wall -Wextra -ffp-contract=fast -dynamiclib -framework Accelerate -framework ImageIO -framework CoreGraphics -framework CoreFoundation ablation.cpp -o ablation.dylib
