#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
for p in 'three 356821 36' 'holes 23131 36' 'holes 813421 50' 'slant 165211 50' 'comb 76461 50'; do
    read -r pattern seed n <<<"$p"
    "$py" gaps.py "$1" "$2" "$3" "$pattern" "$seed" "$n" hb p12_hb p12_hbDot z12_hb z12_hbDot p12_same7 p12_grid110 always_hb >results/end_${pattern}_$seed.csv
done
