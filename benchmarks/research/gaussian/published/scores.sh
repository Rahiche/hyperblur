#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=../challenge:..
py=${PYTHON:-python3}
for group in main validation width stress control; do
    echo "$group"; date -u
    "$py" score.py "$1" "$group" > "$2/quality_$group.csv"
done
"$py" score.py "$1" diagnostic |gzip -n > "$2/diagnostic.csv.gz"
date -u
