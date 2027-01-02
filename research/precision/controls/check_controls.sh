#!/bin/bash
# Requires the packages in ../requirements.txt. No uploads or downloads.
set -euo pipefail
cd "$(dirname "$0")"
python -B floor_regression.py
python -B direct_interval.py ..
python -B signed_control.py --check
python -B signs_check.py
python -B adjudicate.py ..
temp=$(mktemp -d)
trap 'rm -f "$temp/Evidence" "$temp/cases.csv" && rmdir "$temp"' EXIT
ln -s "$(cd .. && pwd)" "$temp/Evidence"
ln -s "$PWD/cpu_scratch/cases.csv" "$temp/cases.csv"
(cd "$temp" && python -B Evidence/controls/cpu_scratch/summary.py && python -B Evidence/controls/cpu_scratch/audit.py)
echo "Review checks passed."
