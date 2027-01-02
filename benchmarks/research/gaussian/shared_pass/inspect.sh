#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
for pattern in holes three slant; do
    seed=356821
    if [ "$pattern" = holes ]; then seed=23131; fi
    "$py" gaps.py "$1" "$2" "$3" "$pattern" "$seed" 36 hb p6_hb p9_hb p12_hb z6_hb z9_hb z12_hb >results/profile_$pattern.csv
done
HB_UPGRADE=1 "$py" match.py "$1" "$2" "$3" main 4619 1 base_hb safe_hb p6_hb p9_hb p12_hb z6_hb z9_hb z12_hb z6_hbDot z9_hbDot z12_hbDot >results/profile_main.csv
