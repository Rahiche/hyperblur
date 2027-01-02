#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bin="build/HyperBlur Metal Lab.app/Contents/MacOS/HyperBlur"
out="${1:-build/run-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$(dirname "$out")"
mkdir "$out"
./build.sh
{
    date -u
    sw_vers
    system_profiler SPDisplaysDataType | grep -E 'Chipset Model|Total Number of Cores|Metal Support'
    sysctl -n hw.memsize
    pmset -g batt
    xcrun swiftc --version
    xcrun metal --version
} >"$out/machine.txt"
MTL_DEBUG_LAYER=1 "$bin" --test >"$out/tests.txt" 2>&1
for seed in 731 293 947; do
    "$bin" --bench "$out/bench-$seed.csv" "$seed"
    "$bin" --stream "$out/stream-$seed.csv" "$seed"
done
"$bin" --serial "$out/serial.csv" 511
"$bin" --controls "$out/controls.csv" 927
"$bin" --variants "$out/variants.csv" 301
"$bin" --quality "$out/quality.json"
"$bin" --preview "$out/Comparison.png"
python3 report.py "$out"
echo "Saved $out"
