#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH=../challenge:..
py=${PYTHON:-python3}
sed 's|5 \* sigma / d)) + 1|5 * sigma / d)) + 7|' ../envelope.py > "$1/model7.py"
PYTHONPATH="$1:$PYTHONPATH" "$py" witness.py "$1" > "$2/witness.csv"
"$py" validation.py "$1" > "$2/spatial.csv"
PYTHON="$py" bash bound.sh "$1" "$2"
