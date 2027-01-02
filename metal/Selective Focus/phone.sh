#!/bin/bash
set -eu
set -o pipefail
cd "$(dirname "$0")"
work="${FOCUS_BUILD:-$HOME/Library/Developer/HyperBlur/SelectiveFocus}"
test "$1" = survey || test "$1" = confirm
gcloud firebase test ios run --type=game-loop --app="$work/$1.ipa" \
  --device=model=iphone16pro,version=18.3,orientation=landscape --timeout=180s \
  --no-record-video --num-flaky-test-attempts=0 --results-history-name="Selective Focus" 2>&1 | tee "$work/$1.log"
