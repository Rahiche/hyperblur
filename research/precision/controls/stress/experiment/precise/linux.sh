#!/bin/bash
# Debian 13 on a fresh, temporary, non-production VM. Run as root from Evidence/.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get -qq -o Acquire::Retries=3 update
apt-get -qq -o Acquire::Retries=3 install -y --no-install-recommends ca-certificates curl clang g++ python3-venv libdigest-sha-perl 
python3 -m venv env
source env/bin/activate
pip install --only-binary=:all: --disable-pip-version-check numpy==2.6.0 JPype1==1.8.1 scipy==1.18.1 Pillow==13.0.0 mpmath==1.3.0
curl --retry 4 --max-time 400 -fsSL https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_valid_HR.zip -o validation.zip
echo '20dd31fd84d777bc1cf5d6b7654a3f569c0aec74458ae094122ad1d0489900fc  validation.zip' |sha256sum -c -
python precise/gram.py build
mkdir -p output
(head -1 /etc/os-release; uname -smr; lscpu | grep -E '^(Model name|CPU\(s\)|Thread|Core|Architecture|Hypervisor vendor)'; clang++ --version|head -1; python --version; pip freeze; sha256sum common/cpu/src/* precise/*.{py,sh} precise/build/*.{cpp,so}) >output/host.txt

mapfile -t cores < <(lscpu -p=CPU,CORE,SOCKET | awk -F, '!/^#/ && !a[$2","$3]++ {print $1}'|head -4)
n=${#cores[@]}; test "$n" -ge 1
pids=()
for j in "${!cores[@]}"; do
 python -u precise/gram.py "${cores[j]}" "$j" "$n" > output/job$j.txt 2>&1 &
 pids+=("$!")
done
err=0
for k in "${pids[@]}";do wait "$k" || err=1;done
test "$err" = 0
