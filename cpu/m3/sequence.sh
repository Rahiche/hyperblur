#!/bin/bash
set -eu
export TMPDIR="$PWD/"
if [[ -n "${1:-}" ]]; then
 while kill -0 "$1" 2>/dev/null; do sleep 0.4; done
fi
v/bin/python -Bu run.py fast medium multi | tee timings.log
v/bin/python -Bu jpeg.py | tee jpeg.log
v/bin/python -Bu run.py slow | tee slow.log
