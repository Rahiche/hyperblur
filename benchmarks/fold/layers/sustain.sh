#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVICE:?set CoreDevice ID}" "${TARGET:?set hardware UDID}"
dir="${1:-build/energy}"
mkdir -p "$dir"
"${PYTHON:-build/telemetry/bin/python}" layers/power.py > "$dir/power.csv" &
monitor=$!
trap 'kill "$monitor" 2>/dev/null || true' EXIT
sleep 2
kill -0 "$monitor"
shift || true
if [[ $# == 0 ]]; then set -- clear prior priorShared shared shared priorShared prior clear; fi
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing --console org.hyperblur.FoldLab sustain "$@" > "$dir/session.log" 2>&1
grep -q '^done' "$dir/session.log"
tr -d '\r' < "$dir/session.log" | sed -n '/^device,/,/^done$/p' > "$dir/session.csv"
sleep 12
