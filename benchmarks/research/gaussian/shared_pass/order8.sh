#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
export HB_UPGRADE=1
for seed in 32911 828811; do
    for group in main fresh extra hard small; do
        "$py" match.py "$1" "$2" "$3" "$group" "$seed" 3 p12_hb p12_same8 >results/retest_${group}_$seed.csv
    done
done
