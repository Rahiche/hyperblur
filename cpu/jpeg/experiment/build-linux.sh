#!/bin/bash
set -eu
clang++ -O3 -std=c++17 -march=native -Wall -Wextra -ffp-contract=fast -shared -fPIC reduced_linux.cpp -o bench.so
