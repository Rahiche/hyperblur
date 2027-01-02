#!/bin/bash
# Re-run in a private copy. Preserve both record and supplied inputs.
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 LC_ALL=C
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 HL_NUM_THREADS=1
export PYTHON=${PYTHON:-python3}
py=$PYTHON
t=$(cd "${1:?absolute authors scratch path}" && pwd)
b=$(cd "${2:?absolute published scratch path}" && pwd)
mkdir "${3:?new experiment scratch path}"
r=$(cd "$3" && pwd)
test -e "$t/edge/run.dylib" && test -e "$b/controls/temp/area.o" && test -e "$t/obj/ready" || exit 2
here=$PWD
g=$r/repro/benchmarks/research/gaussian
mkdir -p "$g/shared_pass/results"
for f in ../authors ../published ../challenge ../*.py ../*.sha256; do ln -s "$here/$f" "$g/$(basename "$f")"; done
ln -s "$here/../../../../native" "$r/repro/native"
cp *.h *.sh *.cpp *.py "$g/shared_pass"
cd "$g/shared_pass"
export PYTHONPATH=../authors:../published:../challenge:..
bash build.sh "$t" "$b" "$r"
cp "$r/shared.dylib" "$r/pass.dylib"
bash upstream.sh "$t" "$r"
for m in sc9 ass; do
    "$py" native.py "$r" "$t" "$m" >"$r/$m.log" 2>&1
done
"$py" coverage.py "$t" "$r" >results/coverage.csv
"$py" live.py "$t" "$b" "$r" sc9 99271 3 >results/sc9.csv 2>"$r/sc9_measure.log"
"$py" live.py "$t" "$b" "$r" ass 57291 3 >results/ass.csv 2>"$r/ass_measure.log"
"$py" gallery.py "$r" >results/gallery.txt
"$py" extra.py "$r" >results/extra.txt
diff "$here/results/gallery.txt" results/gallery.txt
diff "$here/results/extra.txt" results/extra.txt
"$py" validate.py "$t" "$b" "$r" dct >results/validation.csv
"$py" validate.py "$t" "$b" "$r" held >results/ref.csv
"$py" validate.py "$t" "$b" "$r" extra >results/extra.csv
"$py" match.py "$t" "$b" "$r" main 7304 0 hb raw{6,7,8,9,10} same{6,7,8,9,10} tight{7,8,9,10} five{7,8,9,10} >results/tune.csv
"$py" match.py "$t" "$b" "$r" main 64599 1 hb grid0 grid{10,11,12,13,14,16,20,27,110,111,112,113,114,116,120,127} >results/gridsearch.csv
bash paired.sh "$t" "$b" "$r"
bash ladder.sh "$t" "$b" "$r"
bash transfer.sh "$t" "$b" "$r"
bash low.sh "$t" "$b" "$r"
for group in main hard; do
    "$py" tune.py "$t" "$b" "$r" "$group" 36281 0 S-1 D-1 S250 D500 S500 A-1 F-1 s-1 d-1 >results/guard_$group.csv
done
for pattern in three periodic comb slant; do
    "$py" gaps.py "$t" "$b" "$r" "$pattern" 356821 36 hb S-1 D-1 S250 D500 A-1 >results/guard_$pattern.csv
done
"$py" gaps.py "$t" "$b" "$r" holes 23131 36 hb safe_hb tight_hb safe_same7 always_hb safe_grid110 >results/holes.csv
bash inspect.sh "$t" "$b" "$r"
bash verifyguard.sh "$t" "$b" "$r"
bash final.sh "$t" "$b" "$r"
"$py" tail.py "$t" "$b" "$r" 810379 >results/tail.csv
"$py" audit.py "$t" "$b" "$r" >results/audit.csv
bash order8.sh "$t" "$b" "$r"
bash points8.sh "$t" "$b" "$r"
"$py" report.py >results/summary.txt
"$py" chart.py >results/paired.svg
"$py" verify.py >results/verification.txt
bash build.sh "$t" "$b" "$r" check >results/sanitizer.txt
echo "$g/shared_pass/results"
