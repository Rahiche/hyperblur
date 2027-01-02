#!/bin/bash
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
cd "$(dirname "$0")"
: "${TARGET:?Set TARGET to an empty .app path}"
: "${SCENES:?Set SCENES to the demo/ folder}"
: "${IJ:?Set IJ to the ImageJ v1.54p jar}"
echo "2e1a09961dfb41cee66ddc821b2577a41a072566ce45a49bae69267099741e20  $IJ"|shasum -a 256 -c -
[[ ! -e "$TARGET" ]] || { echo "Choose an unused TARGET path" >&2; exit 1; }
work=$(mktemp -d)
trap 'find "$work" -type f -name "*.o" -delete; rmdir "$work"' EXIT
base=../common/cpu; app="$TARGET/Contents"; dest="$app/Resources"
mkdir -p "$app/MacOS" "$dest"
cp "$IJ" "$dest/ij.jar"
javac --release 17 -cp "$IJ" -d "$dest" Live.java
cp -X "$SCENES/tokyo_neon.jpg" "$SCENES/alpine_golden.jpg" "$dest"
for src in "$base"/src/*.cpp; do
 clang++ -O3 -std=c++17 -ffp-contract=off -I"$base/include" -c "$src" -o "$work/$(basename "$src" .cpp).o"
done
swiftc -target arm64-apple-macos14.0 -parse-as-library -O -swift-version 5 -import-objc-header "$base/include/hyperblur.h" App.swift "$work"/*.o -lc++ -o "$app/MacOS/Field"
cp Info.plist "$app/Info.plist"
xattr -cr "$TARGET"
codesign -f -s - "$TARGET"
