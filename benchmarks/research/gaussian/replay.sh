#!/bin/bash
# Run from this directory, in a fresh scratch directory with a Python venv.
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 LC_ALL=C
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
py=${PYTHON:-python3}
mkdir -p "${1:?pass a new scratch directory}"
d=$(cd "$1" && pwd)
out=$d/results
mkdir "$out"
shasum -a 256 -c inputs.sha256
bash kodak.sh "$d" | diff - kodak.sha256
bash berkeley.sh "$d" | diff - berkeley.sha256

timed() {
  "$py" bench.py "$d" "$1" "$2" "$3" > "$out/$4.csv"
}
# Two independently seeded launches with all position-specific taps pre-folded.
INDEXED=1 bash build.sh "$d"
timed control 891 7 control
timed kodak 4799 9 kodak_4799
timed extra 1359 9 extra_1359
timed stress 2115 5 stress_2115
timed kodak 8807 7 kodak_8807
timed extra 3829 7 extra_3829
"$py" rotate.py "$d" 9316 > "$out/rotating_indexed.csv"
INDEXED=1 bash sanitize.sh "$d" > "$out/sanitize.txt"
PYTHON="$py" bash imagej.sh "$d" > "$out/imagej.csv"
for group in control stress kodak extra steps; do
  "$py" quality.py "$d" "$group" > "$out/quality_$group.csv"
done
"$py" envelope.py "$d" > "$out/envelope.csv"

# Same arithmetic with on-demand coefficient folding.
bash build.sh "$d"
timed kodak 55801 7 kodak_compact
"$py" rotate.py "$d" 9316 > "$out/rotating_compact.csv"
timed extra 91854 7 extra_compact
timed stress 8239 5 stress_compact
timed control 654 7 control_compact
bash sanitize.sh "$d" > "$out/sanitize_compact.txt"
"$py" quality.py "$d" rotate > "$out/quality_rotate.csv"

# Challenge with a third reduction stage at large sigma.
DEEP=1 bash build.sh "$d/deep"
ln -s "$d/berkeley" "$d/deep/berkeley"
ln -s "$d/kodak" "$d/deep/kodak"
for seed in 3565 8123; do
  "$py" deep.py "$d" "$seed" time > "$out/deep_$seed.csv"
done
"$py" rotate.py "$d/deep" 12379 > "$out/rotating_deep.csv"
for seed in 4907 52923; do
  "$py" bench.py "$d/deep" berkeley "$seed" 7 | gzip -n > "$out/berkeley_$seed.csv.gz"
done
"$py" quality.py "$d/deep" berkeley | gzip -n > "$out/quality_berkeley.csv.gz"
"$py" deep.py "$d" 3565 quality > "$out/quality_deep.csv"
"$py" quality.py "$d/deep" steps > "$out/quality_steps_deep.csv"
"$py" envelope.py "$d/deep" --deep > "$out/envelope_deep.csv"
DEEP=1 bash sanitize.sh "$d/deep" > "$out/sanitize_deep.txt"
"$py" sensitivity.py "$d/deep" > "$out/sensitivity.csv"
"$py" disputes.py "$d/deep" "$out/quality_berkeley.csv.gz" | gzip -n > "$out/disputes.csv.gz"
"$py" rotate.py "$d/deep" 70581 > "$out/rotating_repeat.csv"
"$py" report.py "$out" | tee "$out/summary.txt"
