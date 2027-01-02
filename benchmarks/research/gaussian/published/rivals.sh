#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
clang++ -O3 -mcpu=native -ffp-contract=off -std=c++17 -Wall -Wextra -dynamiclib rivals.cpp -framework Accelerate -o "$1/rivals.dylib"
