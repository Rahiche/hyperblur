#!/usr/bin/env bash
# Linux x86-64, from the repository root. All generated files stay outside the tree.
set -euo pipefail
archive=${1:?Pass the local DIV2K training HR ZIP}
work=${2:?Pass a fresh external directory}
p=benchmarks/cpu/photos
c=$p/contenders
r=$p/rematch
out="$work/results"
test -f "$archive"
test ! -e "$out"
test ! -e "$work/build"
mkdir -p "$work"
bash "$c/build.sh" "$work/build"
cmp "$work/build/Cargo.lock" "$c/Cargo.lock"
clang++ -O3 -std=c++17 -march=native -ffp-contract=off -fPIC -shared \
    "$p/normalize.cpp" -o "$work/build/normalize.so"
python3 "$p/blender/build.py" "$work/build/blender"
python3 "$p/blender/probes.py" "$work/build/blender/blender.so" "$work/probes.json"
python3 -u "$r/compete.py" --archive "$archive" --build "$work/build" --out "$out"
python3 -u "$r/duel.py" --archive "$archive" --build "$work/build" --out "$out"
python3 "$c/check_area.py" "$work/build/pyramid.so" "$out/settings.json"
python3 - "$work" <<'PY'
import hashlib
import json
import sys
from pathlib import Path

work = Path(sys.argv[1])
file = work / "results/settings.json"
data = json.loads(file.read_text())
for name in ("normalize.so", "blender/blender.so"):
    data["binary_sha256"][name] = hashlib.sha256((work / "build" / name).read_bytes()).hexdigest()
file.write_text(json.dumps(data, indent=2) + "\n")
PY
cp "$work/probes.json" "$out/"
awk '{ print $2 }' benchmarks/results/cpu-rematch/sources.sha256 | xargs sha256sum > "$out/sources.sha256"
python3 "$r/results.py" --data "$out" --write --check-sources
