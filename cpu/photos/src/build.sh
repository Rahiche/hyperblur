#!/bin/bash
set -euo pipefail
python3 extract.py
for name in blender hb oracle;do
 fpc=fast; if [ "$name" = hb ];then fpc=off;fi
 clang++ -O3 -march=native -std=c++20 -ffp-contract="$fpc" -fPIC -shared "$name.cpp" -o "$name.so"
done
