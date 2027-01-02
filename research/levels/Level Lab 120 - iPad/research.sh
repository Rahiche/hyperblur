#!/bin/bash
set -eu
cd "$(dirname "$0")"; D="$PWD"
: "${DEVICE:?Set DEVICE to the paired iPad identifier}"
name=$1
[[ "$name" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 2
test ! -e "Research/Results/$name"
export DEVICECTL_CHILD_STUDY="$name" DEVICECTL_CHILD_REVERSE="$2" DEVICECTL_CHILD_OUT="$3" DEVICECTL_CHILD_GRIDS="$4" DEVICECTL_CHILD_ROUNDS="$5"
app=org.hyperblur.FourProbe
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$app"
mkdir -p Research/Results
temp=$(mktemp -d)
args=(--device "$DEVICE" --domain-type appDataContainer --domain-identifier "$app" --timeout 45 --quiet)
for t in {1..50};do
 sleep 6
 if xcrun devicectl device copy from "${args[@]}" --source "Documents/$name/done.txt" --destination "$temp/done" >"$temp/log" 2>&1;then
  xcrun devicectl device copy from "${args[@]}" --source "Documents/$name" --destination "$D/Research/Results/$name"
  cat "Research/Results/$name/meta.txt"
  wc -l "Research/Results/$name/timings.csv"
  exit 0
 fi
done
exit 1
