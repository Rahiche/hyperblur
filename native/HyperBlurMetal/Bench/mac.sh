#!/bin/bash
set -eu
cd "$(dirname "$0")"
export FOCUS_TEST="$PWD/Results/$1"
"${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/VariableMetal}/Build/Products/Release/Selective Focus.app/Contents/MacOS/Selective Focus"
