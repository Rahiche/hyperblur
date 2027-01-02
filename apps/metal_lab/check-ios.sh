#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun -sdk iphoneos metal -std=metal3.0 -mios-version-min=16.0 -c Core/HyperBlur.metal -o build/ios.air
xcrun -sdk iphoneos metallib build/ios.air -o build/ios.metallib
xcrun -sdk iphoneos swiftc -target arm64-apple-ios16.0 -parse-as-library -emit-object -O Core/HyperBlur.swift -o build/ios.o
echo "Core compiled for arm64 iOS 16. This checks compilation only."
