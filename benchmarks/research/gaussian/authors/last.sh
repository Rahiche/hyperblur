#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
measure(){ "$py" measure.py "$t" "$b" "$@"; }
for seed in 642317 171431; do
    measure main "$seed" 4 old 47 55 57 fft > "$out/last_$seed.csv"
    measure hard "$seed" 3 old 55 > "$out/allten_$seed.csv"
    measure stress "$seed" 3 55 fft > "$out/fallback_$seed.csv"
done
measure external 48931 4 55 > "$out/hd3.csv"
measure small 12793 4 55 > "$out/crop3.csv"
"$py" cutoff.py "$t" "$b" 271831 20 55 > "$out/thin.csv"
"$py" cutoff.py "$t" "$b" 150011 32 55 > "$out/thin2.csv"
"$py" cutoff.py "$t" "$b" 871729 40 old 55 fft > "$out/finalstrokes.csv"
