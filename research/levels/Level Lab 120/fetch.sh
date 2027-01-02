#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="${LAB_BUILD:-$HOME/Library/Developer/HyperBlur/LevelPace/Derived}"
dir=$(sed -n 's/.*storage\/browser\/\(.*\)\].*/\1/p' "$work/$1.log"|head -1)
test -n "$dir"
gcloud storage ls --recursive "gs://$dir" > "$work/$1.files"
mkdir -p "Results/$1"
grep -E '/(device.txt|frames.csv|blocks.csv|failure.txt|poses12.mp4|poses13.mp4|poses.csv)$' "$work/$1.files" |gcloud storage cp --read-paths-from-stdin "Results/$1/"
test -f "Results/$1/frames.csv"
cat "Results/$1/device.txt"
