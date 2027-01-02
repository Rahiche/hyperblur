#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=.. LC_ALL=C
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
mkdir -p "${1:?pass new scratch directory}"
d=$(cd "$1" && pwd)
out=$d/results
mkdir "$out"
(cd .. && shasum -a 256 -c challenge/original.sha256 && shasum -a 256 -c inputs.sha256)
"$py" photos.py "$d" | diff - photos.txt
bash ../berkeley.sh "$d" | diff - ../berkeley.sha256
bash build.sh "$d"
bash sanitize.sh "$d" | tee "$out/sanitizer.txt"
PYTHON="$py" bash collect.sh "$d" "$out"
"$py" decisions.py "$d" "$out" | gzip -n > "$out/decisions.csv.gz"
"$py" steps.py "$d" > "$out/steps.csv"
"$py" counterexample.py "$d" > "$out/counterexample.csv"
PYTHON="$py" bash ablate.sh "$d" "$out"
"$py" compare.py "$d" "$out" > "$out/compare.csv"
"$py" report.py "$out" | tee "$out/summary.txt"
