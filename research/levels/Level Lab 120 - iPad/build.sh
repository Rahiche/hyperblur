#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="${LAB_BUILD:-$HOME/Library/Developer/HyperBlur/LevelPace/Derived}"
mkdir -p "$work"
mode="${1:-mac}"
scheme="Level Lab 120 iOS"
dest="generic/platform=iOS"
args=(CODE_SIGNING_ALLOWED=NO)
case "$mode" in
  mac) scheme='Level Lab 120';dest='platform=macOS,arch=arm64';args=(CODE_SIGN_IDENTITY=-) ;;
  sim) dest='generic/platform=iOS Simulator' ;;
  ios) ;;
  lab) args+=("SWIFT_ACTIVE_COMPILATION_CONDITIONS=PHONE_LAB ${ORDER_FLAG:-}" LAB_PLIST=App/GameLoop.plist) ;;
  *) exit 2 ;;
esac
xcodebuild -quiet -project Source/LevelLab.xcodeproj -scheme "$scheme" -configuration Release -destination "$dest" -derivedDataPath "$work" "${args[@]}" build
if [[ $mode = lab ]]; then
  pack=$(mktemp -d "$work/pack.XXXXXX")
  mkdir "$pack/Payload"
  app="Level Lab 120 iOS.app"
  ditto "$work/Build/Products/Release-iphoneos/$app" "$pack/Payload/$app"
  cd "$pack"
  codesign -f -s 'Apple Development' --timestamp=none "Payload/$app"
  codesign --verify --deep "Payload/$app"
  zip -qrX "$pack/app.ipa" Payload
  cp "$pack/app.ipa" "$work/app.ipa"
fi
