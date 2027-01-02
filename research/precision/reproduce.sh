#!/bin/bash
# Use a writable copy. Rebuild results from stored trials and checked constructions.
set -euo pipefail
cd "$(dirname "$0")"; export PYTHONDONTWRITEBYTECODE=1
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
(
 cd continuous
 python check_counts.py > ../results/counts.txt
 python variants.py > /dev/null
 python relocate.py
 python rounding.py > ../results/rounding.txt
 python dual.py > ../results/dual.txt
 python bits.py
 python threshold.py
 python finalize.py
 python plot.py
 python laws.py >/dev/null
 python crossover.py >/dev/null
 python report.py >../results/gpu.txt
)
python precise/analyze.py
(cd results; python ../precise/stencil.py)
(cd precise; python operator.py > ../results/polynomial.txt)
python validation/audit.py
