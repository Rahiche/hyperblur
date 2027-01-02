#!/bin/bash
# Run in a fresh copy of the extracted benchmark directory on an Apple Silicon Mac.
set -euo pipefail
cd "$(dirname "$0")"
export TMPDIR="$PWD/" PIP_CACHE_DIR="$PWD/pip-cache" PIP_DISABLE_PIP_VERSION_CHECK=1
python3 -m venv v
v/bin/python -m pip install -r requirements.txt
bash buildbench.sh
bash build.sh
./blur_cpu test
v/bin/python -Bu run.py | tee cpu.log
v/bin/python -Bu jpeg.py | tee jpeg.log
if [[ ! -d im ]]; then bash buildIM.sh; fi
mkdir -p im/local/lib
ln -sf "$PWD"/im/MagickCore/.libs/libMagickCore-7.Q16HDRI.10.dylib im/local/lib/
v/bin/python -Bu magick.py | tee im.log
v/bin/python -Bu guard.py | tee guard.log
v/bin/python -Bu guard.py multi | tee guard-gcd.log
v/bin/python -Bu pattern.py | tee pattern.log
v/bin/python -B report.py
