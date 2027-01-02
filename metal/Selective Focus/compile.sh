#!/bin/bash
set -eu
work="${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}"
mkdir -p "$work"
cd "$(dirname "$0")/Source/Examples/Glass"
if [[ "$1" = mac ]]; then
  xcodebuild -quiet -project SelectiveFocus.xcodeproj -scheme 'Selective Focus' -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work" build
else
  opts='HARBOR_GAME_LOOP'
  if [[ "$1" = confirm ]]; then opts="$opts CONFIRM"; fi
  xcodebuild -quiet -project SelectiveFocus.xcodeproj -scheme 'Selective Focus iOS' -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$work" CODE_SIGNING_ALLOWED=NO SWIFT_ACTIVE_COMPILATION_CONDITIONS="$opts" FOCUS_PLIST=App/GameLoop.plist build
fi
