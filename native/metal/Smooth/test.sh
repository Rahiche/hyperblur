#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/hyperblur-smooth.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun -sdk macosx metal -std=metal3.1 -O3 -c Smooth.metal -o "$scratch/Smooth.air"
xcrun -sdk macosx metallib "$scratch/Smooth.air" -o "$scratch/Smooth.metallib"
xcrun swiftc -O HyperBlurSmooth.swift tests/main.swift -o "$scratch/test"
"$scratch/test" "$scratch/Smooth.metallib" "$@"
