#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="${LAB_BUILD:-$HOME/Library/Developer/HyperBlur/LevelLab/Derived}"
dir=$(sed -n 's/.*storage\/browser\/\(.*\)\].*/\1/p' "$work/$1.log"|head -1)
test -n "$dir"
gcloud storage ls --recursive "gs://$dir" > "$work/$1.files"
mkdir -p "Results/$1"
grep -E '/(device.txt|memory.csv|quality-[0-9-]+.csv|timing.csv|probe.csv|failure.txt|seven.png|six.png)$' "$work/$1.files" |gcloud storage cp --read-paths-from-stdin "Results/$1/"
test -f "Results/$1/timing.csv"
cat "Results/$1/device.txt"
