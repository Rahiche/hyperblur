#!/bin/bash
# Run in a private copy. The first three inputs are parent study scratch directories.
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
export PYTHONPATH="$PWD/../authors:$PWD/../published:$PWD/../challenge:$PWD/.."
py=${PYTHON:-python3}
t=$1 b=$2 r=$3 m=$4
mkdir "$m"
mkdir "$m/source" "$m/source/results"
cp *.py *.sh *.cpp index.html "$m/source"
cp results/viewer.csv "$m/source/results"
cd "$m/source"
bash build.sh "$b" "$m"
"$py" engine.py "$t" "$b" "$m" 38121 4 default fast tier3 a_4_8 a_8_8 a_8_16 a_16_16 ass0 ass256 >results/first.csv
"$py" study.py "$t" "$b" "$m" steps default fast a_8_16 a_4_8 a_8_8 tier3 ass0 ass384 >results/step_full.csv
"$py" study.py "$t" "$b" "$m" compare default a_8_8 a_8_16 a_4_8 tier3 ass0 skip >results/pan.csv
for seed in 907331 713471;do "$py" motion_time.py "$t" "$b" "$m" "$r" "$seed" 12 >"results/frames_$seed.csv";done
"$py" gallery.py "$t" "$b" "$m" "$m/player" >results/loops.csv
bash perceptual.sh "$m/player"
mv "$m/player/assets/rail/skip" "$m/analysis_only"
cp index.html "$m/player"
"$py" report.py >results/summary.txt
