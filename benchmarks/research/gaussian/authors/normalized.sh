#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 out=$3
export PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
measure(){ "${PYTHON:-python3}" measure.py "$t" "$b" "$@"; }
for seed in 80543 61051; do
    measure main "$seed" 5 old 32 43 47 49 ass384 > "$out/normalized_$seed.csv"
    measure hard "$seed" 3 old 47 > "$out/witness_$seed.csv"
    measure stress "$seed" 3 47 fft > "$out/caps_$seed.csv"
done
measure external 87877 4 47 > "$out/hd2.csv"
measure small 33871 4 47 > "$out/crop2.csv"
"${PYTHON:-python3}" variants.py "$t" "$b" -764577 8 47 > "$out/normalizedweak.csv"
"${PYTHON:-python3}" variants.py "$t" "$b" -897431 20 old 43 47 fft > "$out/newweak.csv"
