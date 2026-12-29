#!/bin/sh
# Cross-compile two self-contained binaries with Zig 0.15.2.
set -eu
cd "$(dirname "$0")"
for pair in x86_64-linux-musl:blur_cpu_linux x86_64-windows-gnu:blur_cpu_windows.exe; do
    zig c++ -target "${pair%:*}" -mcpu=x86_64_v2 -O3 -std=c++17 -Wall -Wextra \
      -fno-exceptions -fno-rtti -ffp-contract=fast -UNDEBUG -s -static \
      blur_cpu.cpp -o "${pair#*:}"
done
