#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
export HB_UPGRADE=1
for seed in 178349 500251; do
    for group in main fresh extra small hard; do
        methods=(base_hb p12_hb p12_hbDot z12_hb z12_hbDot p12_same7)
        if [[ $group == main || $group == fresh || $group == extra ]]; then
            methods+=(p12_grid110 p12_gridDot110 z12_grid110 z12_gridDot110)
        fi
        "$py" match.py "$1" "$2" "$3" "$group" "$seed" 4 "${methods[@]}" >"results/end_${group}_$seed.csv"
    done
done
