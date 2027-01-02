#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1
p=/opt/homebrew/opt
clang -std=c11 -O3 -mcpu=native -I"$p/freetype/include/freetype2" -I"$t/libass-0.17.4/libass" -dynamiclib ass.c "$p/libass/lib/libass.a" -Wl,-dead_strip -L/opt/homebrew/lib -lfreetype -lharfbuzz -lfribidi -lunibreak -liconv -framework ApplicationServices -o "$t/ass.dylib"
