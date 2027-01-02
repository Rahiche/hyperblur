#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Results/frames
export FOCUS_CHECK="$PWD/Results/frames"
"${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}/Build/Products/Release/Selective Focus.app/Contents/MacOS/Selective Focus" > Results/edges.csv
