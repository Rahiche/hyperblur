#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
b="${STUDIO_BUILD:-$root/build/studio}"
app="${STUDIO_APP:-$root/build/HyperBlur Studio.app}"
lib="$app/Contents/Frameworks"
res="$app/Contents/Resources"
bin="$app/Contents/MacOS"
study="$root/benchmarks/research/gaussian/published"
mkdir -p "$lib" "$res" "$bin" "$b"
if [[ ${REUSE_KERNELS:-0} != 1 ]]; then
  bash "$study/build.sh" "$b/kernels"
fi
bash "$study/../authors/guard.sh" "$b/kernels" "$b" edge
cp "$study/../authors/rounding.png" "$res/"
cp "$b/edge/run.dylib" "$lib/accuracy.dylib"
cp "$b/kernels/run.dylib" "$lib/previous.dylib"
cp "$b/kernels/controls/current/run.dylib" "$lib/speed.dylib"
cp "$b/kernels/rivals.dylib" "$lib/fft.dylib"
cp "$root/docs/assets/"*.jpg "$res/"
for x in kyoto duck; do
  if [[ -f "${STUDIO_PHOTOS:-$b/photos}/$x.jpg" ]]; then
    path="${STUDIO_PHOTOS:-$b/photos}/$x.jpg"
    expected=$(awk -v x="$x" '$1==x {print $4}' "$study/gallery.txt")
    echo "$expected  $path" | shasum -a 256 -c -
    cp "$path" "$res/$x.jpg"
  fi
done
cp Info.plist "$app/Contents/"
clang++ -std=c++17 -O3 -Wall -Wextra -c Studio.cpp -o "$b/Studio.o"
gpu="$root/native/metal/Smooth"
xcrun -sdk macosx metal -std=metal3.1 -O3 -c "$gpu/Smooth.metal" -o "$b/Smooth.air"
xcrun -sdk macosx metallib "$b/Smooth.air" -o "$res/HyperBlurSmooth.metallib"
swiftc -swift-version 5 -O -import-objc-header Studio.h -framework SwiftUI -framework AppKit -framework ImageIO -framework Metal -framework MetalPerformanceShaders -lc++ "$gpu/HyperBlurSmooth.swift" "$b/Studio.o" *.swift -o "$bin/Studio"
"$bin/Studio" --icon "$b/Studio.iconset"
iconutil -c icns "$b/Studio.iconset" -o "$res/Studio.icns"
codesign --force --deep --sign - "$app"
echo "$app"
if [[ ${1:-} == --open ]]; then open "$app"; fi
