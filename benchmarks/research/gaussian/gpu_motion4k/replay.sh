#!/bin/bash
# Write a separate capture tree by default. The archived records stay in results/.
set -euo pipefail
cd "$(dirname "$0")"
export D="${D:-$(mktemp -d /tmp/hb-motion-gpu.XXXXXX)}"
export P="${P:-python3}"
export A="${A:-/tmp/hb64da-speed/authors}"
export TMPDIR="$D" PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
mkdir -p "$D"
printf 'GPU work directory %s\n' "$D"
./build.sh
"$P" quality.py prepare
OUT="$D/final" "$P" study.py timings
OUT="$D/extra" "$P" study.py extra
OUT="$D/fine" "$P" study.py fine
OUT="$D/final" "$P" study.py quality
"$P" verify.py | tee "$D/verify.txt"
OUT="$D/final" "$P" summarize.py > "$D/report.txt"
OUT="$D/extra" "$P" summarize.py extra > "$D/extra.txt"
OUT="$D/fine" "$P" summarize.py fine > "$D/fine.txt"
printf 'Comparison %s/viewer/index.html\n' "$D"
