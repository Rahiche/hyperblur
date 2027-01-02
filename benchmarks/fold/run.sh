#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-mac}
case "${2:-}" in
    ""|quick|bench|quality|pilot|race|repeat|audit|ablate|confirm|retake|motion|matched|systems|trial|detail|rerun|direct|back|inspect|borrow|reverse|proof|drift|layercheck|tune) ;;
    demo|smoke|sustain|profile|panels) [[ "$mode" == ipad ]] || { echo "Use ipad for demo or smoke"; exit 1; } ;;
    *) echo "Unknown run mode. See study/README.md"; exit 1 ;;
esac
[[ "$mode" == mac || "$mode" == ipad ]] || { echo "Use mac or ipad"; exit 1; }
out="$PWD/build/$mode"
mkdir -p "$out"
id=org.hyperblur.FoldLab
case "$mode" in
    mac) sdk=macosx; target=arm64-apple-macosx14.0; app="$out" ;;
    ipad) sdk=iphoneos; target=arm64-apple-ios17.0; app="$out/FoldLab.app"
        : "${DEVICE:?set DEVICE to your iPad identifier}"
        : "${PROFILE:?set PROFILE to a local development profile path}"
        mkdir -p "$app"
        cp Info.plist "$app"
        xcrun swift checks/Icon.swift "$app"
        ;;
    *) echo "Use mac or ipad"; exit 1 ;;
esac
cp ../../apps/flutter_demo/assets/images/{tokyo_neon,alpine_golden}.jpg "$app/"
case "${2:-}" in
    systems|trial|detail|rerun|direct|back|inspect|borrow|reverse|proof)
        fixtures="${FIXTURES:-$HOME/Library/Developer/HyperBlur/FlutterWide/flutter/engine/src/flutter/impeller/fixtures}"
        if [[ -d "$fixtures" ]]; then
            cp "$fixtures"/{bay_bridge,boston,airplane}.jpg "$app/"
        else
            rm -f "$app"/{bay_bridge,boston,airplane}.jpg
        fi ;;
    *) rm -f "$app"/{bay_bridge,boston,airplane}.jpg ;;
esac
sources=(*.swift study/*.swift systems/*.swift layers/*.swift)
prior=../../native/HyperBlurMetal/Sources/HyperBlurMetal
if [[ -e "$prior/HyperBlur.swift" && ${PRIOR:-1} == 1 ]]; then
    sources+=(-D PRIOR "$prior/HyperBlur.swift" "$out/Module.swift")
    echo 'import Foundation
extension Bundle { static var module: Bundle { .main } }' > "$out/Module.swift"
    cat Fold.metal "$prior/HyperBlur.metal" > "$out/all.metal"
else
    cp Fold.metal "$out/all.metal"
fi
cat study/*.metal systems/Tile.metal systems/Borrow.metal layers/*.metal >> "$out/all.metal"
xcrun -sdk "$sdk" metal -target "air64-${target#arm64-}" -std=metal3.0 -c "$out/all.metal" -o "$out/kernels.air"
xcrun -sdk "$sdk" metallib "$out/kernels.air" -o "$app/default.metallib"
xcrun -sdk "$sdk" swiftc -sdk "$(xcrun -sdk "$sdk" --show-sdk-path)" -target "$target" -O -whole-module-optimization -parse-as-library "${sources[@]}" -o "$app/FoldLab"
if [[ "$mode" == mac ]]; then
    "$app/FoldLab" "${2:-bench}"
    exit
fi
security cms -D -i "$PROFILE" > "$out/profile.plist"
team=$(plutil -extract TeamIdentifier.0 raw "$out/profile.plist")
plutil -extract Entitlements xml1 -o "$out/entitlements.plist" "$out/profile.plist"
plutil -replace application-identifier -string "$team.$id" "$out/entitlements.plist"
plutil -replace keychain-access-groups -json "[\"$team.$id\"]" "$out/entitlements.plist"
cp "$PROFILE" "$app/embedded.mobileprovision"
codesign -f -s "${SIGN_IDENTITY:-Apple Development}" --timestamp=none --entitlements "$out/entitlements.plist" "$app"
xcrun devicectl device install app --device "$DEVICE" "$app"
launch=(xcrun devicectl device process launch --device "$DEVICE" --terminate-existing)
if [[ ${2:-demo} == demo ]]; then
    "${launch[@]}" "$id" demo
else
    "${launch[@]}" --console "$id" "$2" | tee "$out/$2.log"
    grep -q 'exit code 0' "$out/$2.log"
fi
