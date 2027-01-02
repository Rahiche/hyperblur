#!/bin/bash
# Use existing parent scratch directories. All outputs go into a new directory.
set -euo pipefail
cd "$(dirname "$0")"
py=${PYTHON:-python3}
export PYTHONDONTWRITEBYTECODE=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
export PYTHONPATH="$PWD/../motion4k:$PWD/../motion:$PWD/../authors:$PWD/../published:$PWD/../challenge:$PWD/.."
t=$1 b=$2 r=$3 v=$4
mkdir "$v"
mkdir "$v/results"
res="$v/results"
bash ../motion/build.sh "$b" "$v"
bash ../motion4k/build.sh "$b" "$v"
bash build.sh "$v"
bash verify.sh "$v" > "$res/sanitizers.txt"
args=("$t" "$b" "$v" "$v" "$r/gallery" "$v")
run=("$py" trial.py "${args[@]}")
"${run[@]}" check > "$res/check.txt"
"$py" algebra.py >"$res/identity.txt"
"$py" validation.py "${args[@]}" >"$res/model_check.txt"
screen=(0 35 21 22 23 25 31 32 33 52 53 100 122 123 132 133)
for task in steps patterns;do "${run[@]}" "$task" "${screen[@]}" >"$res/$task.csv"; done
"${run[@]}" time 19801 4 4 development "${screen[@]}" > "$res/pilot.csv"
modes=(0 32 54 100 132 154)
for seed in 24257 190763;do
  for n in 4 1;do
    "${run[@]}" time "$seed" 12 "$n" test "${modes[@]}" >"$res/test_${seed}_$n.csv"
  done
done
for seed in 33247 73819;do
  for n in 4 1;do
    "${run[@]}" time "$seed" 10 "$n" test 0 100 200 201 >"$res/direct_${seed}_$n.csv"
  done
done
for task in steps patterns photos width;do
  prefix=
  if [[ $task == steps || $task == patterns ]];then prefix=final_;fi
  "${run[@]}" "$task" "${modes[@]}" >"$res/$prefix$task.csv"
  "${run[@]}" "$task" 200 201 >"$res/direct_$task.csv"
done
"$py" - "${args[@]}" "$res" <<'PY'
import sys,contextlib
from pathlib import Path
import pans,witness
args=list(map(Path,sys.argv[1:7]))
for obj,methodlist,stem in [(pans,(0,32,54,100,132,154),'pans'),(pans,(200,201),'direct_pans'),(witness,(0,32,54,100,132,154),'witness'),(witness,(0,32,54,100,132,154,200,201),'all_witness')]:
    obj.MODES=methodlist
    with open(Path(sys.argv[7])/(stem+'.csv'),'w') as file,contextlib.redirect_stdout(file):
        obj.run(*args)
PY
cp report.py "$v/"
(cd "$v" && "$py" report.py >results/report.txt)
