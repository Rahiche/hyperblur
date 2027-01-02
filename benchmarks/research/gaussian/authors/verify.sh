#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
bash check.sh "$b" "$t" > "$out/sanitizer.txt"
"$py" regression.py "$t" "$b" > "$out/regression.csv"
"$py" score.py "$t" "$out" main hard stress external small > "$out/quality.csv"
"$py" full.py "$t" "$b" "$out" > "$out/full.csv"
"$py" regression.py "$t" "$b" 55 > "$out/regression55.csv"
"$py" full.py "$t" "$b" "$out" 55 > "$out/full55.csv"
"$py" audit.py "$out"
"$py" report.py "$out" > "$out/summary.txt"
