#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=../challenge:.. LC_ALL=C
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
export PYTHON=${PYTHON:-python3}
py=$PYTHON
mkdir -p "${1:?pass an empty scratch path}"
d=$(cd "$1" && pwd)
out=$d/results
mkdir "$out"
(cd ../challenge && shasum -a 256 -c source.sha256)
(cd .. && shasum -a 256 -c challenge/original.sha256 && shasum -a 256 -c inputs.sha256)
"$py" inputs.py "$d" | diff - gallery.txt
file=$d/BSR_bsds500.tgz
if [[ ! -f "$file" ]]; then
  curl -fsSL --retry 2 -o "$file" https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/grouping/BSR/BSR_bsds500.tgz
fi
echo "97e49d31764f3912f0c4122707d53062ac9e783ba0f095e447a4d53c1a41af8e  $file" | shasum -a 256 -c -
for split in train val; do
    mkdir -p "$d/$split"
    tar -xzf "$file" -C "$d/$split" --strip-components 5 "BSR/BSDS500/data/images/$split/*.jpg"
    (cd "$d/$split" && shasum -a 256 *.jpg) | diff - "$split.sha256"
done
bash build.sh "$d"
bash java.sh "$d" "$out"
bash timings.sh "$d" "$out"
bash scores.sh "$d" "$out"
bash stress.sh "$d" "$out"
bash sanitize.sh "$d" | tee "$out/sanitizer.txt"
bash extra.sh "$d" "$out"
bash more.sh "$d" "$out"
"$py" score.py "$d" train > "$out/quality_train.csv"
"$py" audit.py "$d" > "$out/direct.csv"
for seed in 11123 35877; do
    "$py" fallback.py "$d" "$seed" > "$out/fallback_$seed.csv"
done
"$py" report.py "$out" | tee "$out/summary.txt"
