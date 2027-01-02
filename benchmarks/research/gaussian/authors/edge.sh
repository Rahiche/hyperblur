#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
"$py" cutoff.py "$t" "$b" 271831 20 51 > "$out/jump.csv"
for seed in 93239 27761; do
   "$py" measure.py "$t" "$b" main "$seed" 5 old 47 51 53 > "$out/edge_$seed.csv"
done
"$py" cutoff.py "$t" "$b" 150011 32 old 47 51 fft > "$out/blind.csv"
