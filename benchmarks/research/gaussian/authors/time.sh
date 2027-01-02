#!/usr/bin/env bash
set -eu
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
measure(){ "${PYTHON:-python3}" measure.py "$t" "$b" "$@"; }
for seed in 13363 77719; do
 measure main "$seed" 4 old 18 21 28 29 ass0 ass384 fft 16 > "$out/main_$seed.csv"
 measure hard "$seed" 3 old 18 21 29 16 fft > "$out/hard_$seed.csv"
 measure stress "$seed" 3 old 21 29 16 fft > "$out/stress_$seed.csv"
done
measure main 19843 3 op6 > "$out/cvall.csv"
measure external 53931 3 op6 op14 op15 > "$out/external.csv"
measure external 98712 2 op0 > "$out/cvgauss.csv"
