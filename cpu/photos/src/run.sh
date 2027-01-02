#!/bin/bash
# Run in a new Linux x86-64 working directory containing a copy of these sources only.
set -euo pipefail
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OPENCV_OPENCL_RUNTIME=disabled
if [ -e test.csv ];then echo 'Choose a fresh work directory.'; exit 1;fi
bash build.sh
clang++ -O3 -march=native -std=c++20 -ffp-contract=off -fPIC -shared convert.cpp -o convert.so
(head -1 /etc/os-release; uname -smr; lscpu | grep -E '^(Model name|CPU\(s\)|Thread|Core|Architecture|Hypervisor vendor)'; clang++ --version; python --version; pip freeze) > machine.txt
if [ ! -f div2k.zip ];then curl -fLsS --retry 2 https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip -o div2k.zip;fi
sha256sum div2k.zip >archive.sha
if [ -e expected.sha ];then sha256sum -c expected.sha;fi
python prepare.py
python check.py
python contest.py cal
python score.py cal
# To repeat the exact comparison on a different computer, pass the supplied selection file as argument 1.
if [ -n "${1:-}" ];then
 cp selection.json measured_selection.json
 cp "$1" selection.json
 if [ -f "$(dirname "$1")/choices.csv" ];then
  cp choices.csv measured_choices.csv
  cp "$(dirname "$1")/choices.csv" choices.csv
 fi
fi
python contest.py test
python control.py
python referencecheck.py
python balanced.py
for stage in test solo balanced;do python score.py "$stage";done
python integrity.py
python table.py
python sensitivity.py
