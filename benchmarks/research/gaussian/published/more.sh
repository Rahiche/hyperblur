#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$1
out=$2
py=${PYTHON:-python3}
export PYTHONPATH=../challenge:.. PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 OMP_NUM_THREADS=1
sed -e '/^extern "C" Filter \*make/i\
#include "sections.h"
' -e '/case 3:$/a\
        return new Sections(w, h, s);
' -e '/return new Recursive<double, 5>/d' rivals.cpp > "$d/sections.cpp"
clang++ -std=c++17 -O3 -mcpu=native -ffp-contract=off -I. -dynamiclib "$d/sections.cpp" -framework Accelerate -o "$d/sections.dylib"
"$py" more.py "$d" "$out"
