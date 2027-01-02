#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONDONTWRITEBYTECODE=1 PIP_DISABLE_PIP_VERSION_CHECK=1
work=$(mktemp -d "$PWD/replication-XXXXXXXX")
cp *.cpp *.hpp *.py *.jpg build*.sh requirements.txt "$work/"
cd "$work"
python3 -m venv v
source v/bin/activate
python -m pip install --only-binary=:all: -r requirements.txt
case "$(uname -sm)" in
 "Darwin arm64") bash build.sh ;;
 "Linux x86_64") bash build-linux.sh; if [[ "${1:-}" != --mac-inputs ]]; then python prepare.py | tee inputs.log; fi ;;
 *) echo "Supported targets are macOS arm64 and Linux x86_64"; exit 2 ;;
esac
python -u check.py | tee verification.txt
python -u measure.py | tee timing.log
python -u quality.py | tee quality.log
python -u summary.py | tee summary.log
if [[ "$(uname -sm)" == "Darwin arm64" ]];then bash build-ablation.sh; python ablation.py; fi
echo "Outputs in $work"
