#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
a=$1
out=$2
py=${PYTHON:-python3}
export PYTHONPATH=.. PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
for seed in 183373 66239; do
  for g in native width stress test;do
    echo "$seed $g" >&2; date -u >&2
    "$py" measure.py "$a" "$g" "$seed" | gzip -n > "$out/${g}_${seed}.csv.gz"
  done
done
"$py" measure.py "$a" controls 57411 | gzip -n > "$out/controls_57411.csv.gz"
for g in native controls test stress width; do
   echo "quality $g" >&2; date -u >&2
   "$py" measure.py "$a" "$g" quality > "$out/quality_$g.csv"
done
date -u >&2
