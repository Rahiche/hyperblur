#!/bin/bash
# Unchanged auto CPU schedule and demo algorithm settings on a tractable crop.
set -euo pipefail
cd "$(dirname "$0")"
t=$1
b=$2
out=$3
export HL_NUM_THREADS=1 PYTHONPATH=../published:../challenge:.. OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1
sed 's/W=3840, H=2160/W=256, H=256/g; s/64\.\*64\./32.*32./g; s/+"\/names"/+"\/stock-names"/g; s/+"\/"+names/+"\/stock-src-"+names/g' sliding.cpp > "$t/stock.cpp"
SLIDING="$t/stock.cpp" TARGET="$t/stock" bash compile.sh "$t"
"${PYTHON:-python3}" - "$t" <<'PY'
import sys
from pathlib import Path
from measure import cases
t=Path(sys.argv[1])
with (t/'stock-names').open('w') as f:
    for n,x,_ in cases(t,'small'):
        print(n,file=f)
        x.tofile(t/('stock-src-'+n+'.rgba'))
PY
"$t/stock" "$t" stock 3 0 0 75473 4 > "$out/stock.csv" 2> "$t/stock.log"
"$t/stock" "$t" stockpad 3 110 112 58173 4 > "$out/stockpad.csv" 2> "$t/stockpad.log"
"${PYTHON:-python3}" measure.py "$t" "$b" small 9735 3 old 18 21 fft op6 op19 > "$out/small.csv"
