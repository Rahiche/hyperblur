#!/bin/bash
# Run against the installed layers build. Xcode 26.6 on the Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVICE:?set CoreDevice ID}" "${TARGET:?set hardware UDID}"
dir="${1:-build/meters}"
mkdir -p "$dir"
sequence=(clear prior priorShared shared trimOver priorSharedOver)
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing --console org.hyperblur.FoldLab panels "${sequence[@]}" "${sequence[@]}" "${sequence[@]}" "${sequence[@]}" > "$dir/session.log" 2>&1 &
launch=$!
for i in {1..40}; do
    if grep -q '^frame,' "$dir/session.log"; then break; fi
    sleep 0.5
done
export DEVELOPER_DIR="${PROFILE_XCODE:-/Applications/Xcode-26.6.app/Contents/Developer}"
xcrun xctrace record --device "$TARGET" --attach FoldLab --template 'Game Performance Overview' --instrument 'Metal GPU Counters' --time-limit 30s --no-prompt --output "$dir/Stack.trace" >"$dir/trace.log" 2>&1
for name in gpu-counter-info gpu-counter-value; do
    xcrun xctrace export --input "$dir/Stack.trace" --xpath "//table[@schema='$name']" >"$dir/$name.xml"
done
xcrun xctrace export --input "$dir/Stack.trace" --toc >"$dir/toc.xml"
wait "$launch"
python3 layers/counters.py "$dir"
