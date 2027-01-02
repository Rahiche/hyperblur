#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=../challenge:..
py=${PYTHON:-python3}
for seed in 37219 55783;do
  for group in main reuse width stress; do
    echo "$seed $group"; date -u
    "$py" protocol.py "$1" "$group" "$seed" > "$2/${group}_$seed.csv"
  done
done
"$py" protocol.py "$1" control 9087 > "$2/control_9087.csv"
date -u
