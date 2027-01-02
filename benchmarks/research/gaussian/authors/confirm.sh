#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
measure(){ "${PYTHON:-python3}" measure.py "$t" "$b" "$@"; }
for seed in 97461 56731; do
  measure main "$seed" 5 old 32 43 45 ass384 > "$out/repeat_$seed.csv"
  measure hard "$seed" 3 old 43 > "$out/fixed_$seed.csv"
  measure stress "$seed" 3 old 43 fft > "$out/dense_$seed.csv"
done
measure external 24971 4 43 fft old > "$out/hd.csv"
measure small 89127 5 43 > "$out/crop.csv"
"${PYTHON:-python3}" variants.py "$t" "$b" 918473 24 43 > "$out/retest.csv"
"${PYTHON:-python3}" variants.py "$t" "$b" 35759819 20 old 43 fft > "$out/fresh.csv"
"${PYTHON:-python3}" variants.py "$t" "$b" -764577 8 old 43 16 fft > "$out/weak.csv"
