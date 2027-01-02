#!/bin/bash
# Optional scratch preparation if the previous author benchmark has not been run.
set -euo pipefail
cd "$(dirname "$0")"/../authors
export PYTHONDONTWRITEBYTECODE=1 LC_ALL=C PYTHONPATH=../published:../challenge:..
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 HL_NUM_THREADS=1
export PYTHON=${PYTHON:-python3}
py=$PYTHON
mkdir "${1:?pass a new absolute scratch directory}"
t=$(cd "$1" && pwd)
b=$t/previous
mkdir "$b"
(
  cd ../published
  "$py" inputs.py "$b" | diff - gallery.txt
  file="$b/BSR_bsds500.tgz"
  curl -fsSL --retry 2 -o "$file" https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/grouping/BSR/BSR_bsds500.tgz
  echo "97e49d31764f3912f0c4122707d53062ac9e783ba0f095e447a4d53c1a41af8e  $file" | shasum -a 256 -c -
  for split in train val; do
    mkdir "$b/$split"
    tar -xzf "$file" -C "$b/$split" --strip-components 5 "BSR/BSDS500/data/images/$split/*.jpg"
    (cd "$b/$split" && shasum -a 256 *.jpg) | diff - "$split.sha256"
  done
  bash build.sh "$b"
  sed 's|5 \* sigma / d)) + 1|5 * sigma / d)) + 7|' ../envelope.py > "$t/model7.py"
)
"$py" frames.py "$t" "$b"
bash dependencies.sh "$t"
bash guard.sh "$b" "$t" basic
bash guard.sh "$b" "$t" edge
for group in main hard; do
    "$py" measure.py "$t" "$b" "$group" 13363 1 fft >"$t/ref_$group.csv"
done
