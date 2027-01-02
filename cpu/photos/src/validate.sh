#!/bin/bash
# Optional external cross-check. Use an existing Blender binary via BLENDER, or download the pinned one.
set -euo pipefail
if [ -z "${BLENDER:-}" ];then
 if [ ! -f blender.tar.xz ];then curl -fLsS "$(cat build.url)" -o blender.tar.xz;fi
 echo "$(cat build.sha)  blender.tar.xz" | sha256sum -c -
 mkdir -p bl
 tar -xJf blender.tar.xz --strip-components=1 -C bl
 BLENDER=bl/blender
fi
"$BLENDER" --version > version.txt
"$BLENDER" -b -t 1 --factory-startup --python-exit-code 9 --python validate_blender.py >check.log 2>&1
grep -E 'VALIDATION|Sockets' check.log
