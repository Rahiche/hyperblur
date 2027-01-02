#!/bin/bash
# Run with an authorized, existing Firebase Test Lab project. Device charges may apply.
set -euo pipefail
cd "$(dirname "$0")"
project=$1
test "$2" = forward || test "$2" = reverse
work="${LAB_BUILD:-$HOME/Library/Developer/HyperBlur/LevelLab/Derived}"
mkdir -p "$work"
log="$work/$2.log"
test ! -e "$log"
if [[ $2 = reverse ]];then export ORDER_FLAG=REVERSED;else export ORDER_FLAG="";fi
./build.sh lab >"$work/$2-build.log" 2>&1
gcloud firebase test ios run --project="$project" --type=game-loop --app="$work/app.ipa" \
 --device=model=iphone16pro,version=18.3,orientation=portrait --timeout=155s --no-record-video \
 --num-flaky-test-attempts=0 --results-history-name="Level Lab" 2>&1 |tee "$log"
