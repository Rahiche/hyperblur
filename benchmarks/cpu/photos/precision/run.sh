#!/usr/bin/env bash
# Run from repository root, after building the adapters.
set -euo pipefail
build=${1:?External build directory}
archive=${2:?DIV2K_train_HR.zip}
out=${3:?New output directory}
photos=benchmarks/cpu/photos
# Keep the frozen historical source unchanged. Only remove decimal-place
# rounding of the four quality values. Preserve time and width precision.
test "$(grep -Fc 'round(float(v), 5)' "$photos/contenders/bench.py")" = 1
sed 's/round(float(v), 5)/float(v)/' "$photos/contenders/bench.py" > "$build/bench_exact.py"
PYTHONPATH="$(cd "$build" && pwd)" python3 -u "$photos/precision/benchmark.py" \
  --build "$build" --archive "$archive" --out "$out"
