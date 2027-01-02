#!/bin/bash
set -eu
for i in 812 204 548; do
  for w in 1920 3840; do
    python3 lab/benchmarks/weave/run.py live --methods sdk,stable,engine,enginePaint --metal --paired --width "$w" --samples 48 --repeat 2 --seed "$i" --name "trial-$w-$i"
  done
done
python3 lab/benchmarks/weave/run.py fine --width 1920 --methods sdk,stable,engine,enginePaint --name motion
