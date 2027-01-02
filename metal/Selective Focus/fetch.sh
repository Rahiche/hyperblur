#!/bin/bash
set -eu
cd "$(dirname "$0")"
work="${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}"
dir=$(sed -n 's/.*storage\/browser\/\(.*\)\].*/\1/p' "$work/$1.log"|head -1)
test -n "$dir"
gcloud storage ls --recursive "gs://$dir" > "$work/$1.files"
for name in frames quality; do
url=$(grep "/$name.csv$" "$work/$1.files"|head -1)
if [[ -n "$url" ]]; then
  gcloud storage cp "$url" "Results/$1-$name.csv"
fi
done
if [[ -e "Results/$1-frames.csv" ]]; then
  python3 summarize.py "Results/$1-frames.csv" | tee "Results/$1-summary.csv"
else
  tail -12 "$work/$1.files"
fi
