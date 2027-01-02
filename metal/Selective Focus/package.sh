#!/bin/bash
set -eu
cd "$(dirname "$0")"
./compile.sh "$1" > "Results/$1-compile.log" 2>&1 || { grep 'error:' "Results/$1-compile.log" | cut -c1-300; exit 1; }
work="${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}"
out="$(mktemp -d "$work/pack.XXXXXX")"
mkdir -p "$out/Payload"
app="Selective Focus iOS.app"
ditto "$work/Build/Products/Release-iphoneos/$app" "$out/Payload/$app"
cd "$out"
codesign -f -s 'Apple Development' --timestamp=none "Payload/$app"
codesign --verify --deep --verbose "Payload/$app"
plutil -p "Payload/$app/Info.plist" | grep -E "firebase|MinimumFrame|CFBundleIdentifier|Orientations"
zip -qrX "$out/build.ipa" Payload
cp "$out/build.ipa" "$work/$1.ipa"
unzip -l "$work/$1.ipa" | head -25
