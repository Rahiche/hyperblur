#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
for group in main hard; do
    "$py" tune.py "$1" "$2" "$3" "$group" 58131 0 s-1 d-2 d0 d25 d50 d125 d250 d500 d1000 d-1 >"results/low_$group.csv"
done
"$py" gaps.py "$1" "$2" "$3" three 356821 36 hb s-1 d50 d250 d-1 same7 grid110 >results/three.csv
