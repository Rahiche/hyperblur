#!/bin/bash
set -eu
cd "$(dirname "$0")"
for name in survey confirm; do
  if [[ -e "Results/$name-frames.csv" ]]; then
    python3 summarize.py "Results/$name-frames.csv" > "Results/$name-summary.csv"
  fi
done
python3 report.py
