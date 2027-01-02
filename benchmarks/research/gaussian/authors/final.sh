#!/bin/bash
set -eu
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
measure(){ "${PYTHON:-python3}" measure.py "$t" "$b" "$@"; }
for seed in 23719 83429; do
 measure main "$seed" 5 old 32 33 37 39 41 ass384 fft > "$out/final_$seed.csv"
 measure hard "$seed" 3 old 37 39 fft > "$out/repair_$seed.csv"
 measure stress "$seed" 3 old 37 39 fft > "$out/tails_$seed.csv"
done
