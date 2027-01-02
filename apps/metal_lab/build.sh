#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
target="build/HyperBlur Metal Lab.app"
app="$target/Contents"
mkdir -p "$app/MacOS" "$app/Resources" build/Lab.iconset
cp Info.plist "$app/"
cp ../../docs/assets/{tokyo_neon,alpine_golden}.jpg "$app/Resources/"
for src in Core/HyperBlur UI/Display; do
    xcrun -sdk macosx metal -std=metal3.0 -mmacosx-version-min=14.0 -c "$src.metal" -o "build/${src##*/}.air"
done
xcrun -sdk macosx metallib build/HyperBlur.air build/Display.air -o "$app/Resources/default.metallib"
xcrun -sdk macosx swiftc -target arm64-apple-macosx14.0 -O -whole-module-optimization \
    Core/*.swift Lab/*.swift UI/*.swift -o "$app/MacOS/HyperBlur"
"$app/MacOS/HyperBlur" --icons build/Lab.iconset
iconutil -c icns build/Lab.iconset -o "$app/Resources/Lab.icns"
codesign --force --sign - "$target"
codesign --verify --strict "$target"
echo "$PWD/$target"
