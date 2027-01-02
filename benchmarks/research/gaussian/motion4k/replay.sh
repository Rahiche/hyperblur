#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t=$1 b=$2 r=$3 out=$4
py=${PYTHON:-python3}
mkdir "$out"
mkdir "$out"/{results,player}
export PYTHONDONTWRITEBYTECODE=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 HL_NUM_THREADS=1
export PYTHONPATH="$PWD/../motion:$PWD/../authors:$PWD/../published:$PWD/../challenge:$PWD/.."
bash ../motion/build.sh "$b" "$out"
bash build.sh "$b" "$out"
bash parallel.sh "$t" "$b" "$out"
bash sanitize.sh "$b" "$out" >"$out/results/sanitized.txt"
args=("$t" "$b" "$out" "$out" "$r/gallery")
run=("$py" speed.py "$t" "$b" "$out" "$out")
base=(default a_4_8 a_8_16 c_4_16_-8 c_2_16_-8 c_4_16_8 c_4_4_-8)
tent=(t_4_16_-8 t_2_16_-8)
for seed in 58421 104729;do "$py" compare4k.py "${args[@]}" "$seed" 10 default a_8_16 a_4_8 a_4_16 ass0 ass384 c_4_4_-8 c_4_16_8 c_4_16_-8 c_2_16_-8 t_4_16_-8 >"$out/results/final_$seed.csv";done
for seed in 159177 175129;do "$py" compare4k.py "${args[@]}" "$seed" 10 p1_ass0 p4_ass0 p4_a_4_8 p4_default p4_c_4_16_-8 p4_t_4_16_-8 p1_c_4_16_-8 p1_t_4_16_-8 >"$out/results/workers_$seed.csv";done
for task in width photos patterns;do
  more=(ass0 ass384)
  if [[ $task == width ]];then more=(t_4_16_-8 ass384);fi
  if [[ $task == patterns ]];then more=();fi
  "$py" stress.py "${args[@]}" "$task" "${base[@]}" "${more[@]}" >"$out/results/$task.csv"
done
"$py" stress.py "${args[@]}" patterns ass512 >"$out/results/ass_patterns.csv"
"$py" stress.py "${args[@]}" patterns "${tent[@]}" >"$out/results/tent_patterns.csv"
"$py" stress.py "${args[@]}" photos t_4_16_-8 >"$out/results/tent_photos.csv"
"${run[@]}" 1 -2 default a_4_8 a_4_16 c_4_16_-8 c_2_16_-8 c_4_4_-8 ass0 ass384 >"$out/results/steps.csv"
"${run[@]}" 1 -2 t_4_16_-8 >"$out/results/tent_steps.csv"
"$py" clips.py "${args[@]}" "$out/player" >"$out/results/clips.csv"
"$py" clips.py "${args[@]}" "$out/player" t_4_16_-8 >"$out/results/tent_clips.csv"
cp index.html "$out/player/"
cp summary.py record.py "$out/"
for seed in 84267 50137; do
 "$py" compare4k.py "${args[@]}" "$seed" 10 p4_default p4_a_4_8 p4_ass0 p4_c_4_16_-8 p4_q_4_16_-8 p4_r_4_16_-8 p4_v_4_16_-8 p4_s_4_16_-8 > "$out/results/last_$seed.csv"
done
"$py" check_player.py "${args[@]}" "$out/player" p4_r_4_16_-8 p4_s_4_16_-8 >"$out/results/player.txt"
for seed in 41773 161633;do
  "$py" compare4k.py "${args[@]}" "$seed" 6 default c_4_16_-8 t_4_16_-8 r_4_16_-8 s_4_16_-8 p1_ass0 >"$out/results/one_$seed.csv"
done
"$py" continuous.py "${args[@]}" > "$out/results/continuous.csv"
"$py" continuous.py "${args[@]}" > "$out/results/second_sweep.csv"
"$py" tails.py "${args[@]}" >"$out/results/tails.csv"
(cd "$out" && "$py" record.py >results/record.txt)
