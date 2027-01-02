#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Results
export FOCUS_OFFLINE="$PWD/Results/offline.csv"
"${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}/Build/Products/Release/Selective Focus.app/Contents/MacOS/Selective Focus"
