#!/bin/bash
# Usage: ./benchmark.sh [new-output-directory]
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-build/study-$(date +%Y%m%d-%H%M%S)}"
if [ -e "$out" ]; then echo "Choose a new output directory" >&2; exit 1; fi
mkdir -p "$out"
flutter pub get
(cd example && flutter build macos --release --no-pub)
bin="example/build/macos/Build/Products/Release/HyperBlur Flutter.app/Contents/MacOS/HyperBlur Flutter"
{
  sw_vers
  sysctl hw.memsize machdep.cpu.brand_string
  flutter --version
  xcodebuild -version
} > "$out/environment.txt"
for seed in 217 419 983; do
  echo "Running release study $seed"
  HB_FLUTTER_BENCH=$seed "$bin" >"$out/run-$seed.txt"
done
HB_FLUTTER_BENCH=preview "$bin" >"$out/preview.png"
python3 report.py "$out"
echo "Saved $out/REPORT.md"
