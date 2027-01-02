#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 LC_ALL=C PYTHONPATH=../published:../challenge:..
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 HL_NUM_THREADS=1
export PYTHON=${PYTHON:-python3}
py=$PYTHON
mkdir -p "${1:?pass a new absolute scratch directory}"
t=$(cd "$1" && pwd)
out=$t/results
b=$t/previous
mkdir "$out" "$b"
(
  cd ../published
  shasum -a 256 -c source.sha256
  shasum -a 256 -c results.sha256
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
for version in basic planar boost normalized edge; do bash guard.sh "$b" "$t" "$version"; done
for spec in 'loop9 9 320 320 61373' 'tileAuto 3 0 0 8831' 'loop3 3 220 224 9521' 'tile9 9 320 320 11117' 'loop9b 9 320 320 9167'; do
    read -r name k r p seed <<<"$spec"
    "$t/slide-new" "$t" "$name" "$k" "$r" "$p" "$seed" 4 > "$out/$name.csv" 2> "$t/$name.log"
done
bash time.sh "$t" "$b" "$out"
bash small.sh "$t" "$b" "$out"
"$py" measure.py "$t" "$b" main 31153 3 old 32 33 34 35 36 37 38 39 18 > "$out/sweep.csv"
"$py" variants.py "$t" "$b" 736673 18 > "$out/variants.csv"
"$py" variants.py "$t" "$b" 736673 18 29 33 34 35 36 37 38 39 > "$out/transfer.csv"
bash final.sh "$t" "$b" "$out"
"$py" variants.py "$t" "$b" 918473 24 old 37 39 16 fft > "$out/held.csv"
bash confirm.sh "$t" "$b" "$out"
"$py" probe.py "$t" > "$out/probe.txt"
bash normalized.sh "$t" "$b" "$out"
"$py" cutoff.py "$t" "$b" 271831 20 > "$out/cutoff.csv"
"$py" locator.py "$out" > "$out/locator.txt"
bash edge.sh "$t" "$b" "$out"
bash last.sh "$t" "$b" "$out"
bash verify.sh "$t" "$b" "$out"
