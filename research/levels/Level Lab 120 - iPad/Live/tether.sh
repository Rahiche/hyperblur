#!/bin/bash
# Run a signed local build on the selected, paired iOS / iPadOS device.
set -euo pipefail
cd "$(dirname "$0")"
: "${DEVICE:?Set DEVICE to the identifier reported by xcrun devicectl list devices}"
bundle='org.hyperblur.FourProbe'
cmd="$1"
name="$2"
if [[ ! "$name" =~ ^[A-Za-z0-9-]{1,32}$ ]]; then echo "Use a unique short alphanumeric run name"; exit 2; fi
case "$cmd" in
 launch)
   test ! -e "Pad/$name"
   export DEVICECTL_CHILD_PACE_RUN="$name" DEVICECTL_CHILD_PACE_GRIDS="${3:-992}"
   for key in WIDTH SWEEP REVERSE SECONDS CLIP POLICY STORAGE; do
     ref="PACE_$key"
     if [[ -n "${!ref:-}" ]]; then export "DEVICECTL_CHILD_PACE_$key"="${!ref}"; fi
   done
   xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$bundle"
   ;;
 fetch)
   mkdir -p Pad
   test ! -e "Pad/$name"
   temp=$(mktemp -d)
   xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$bundle" --source "Documents/Trials/$name" --destination "$temp/$name" --timeout 60
   test -s "$temp/$name/frames.csv"
   mv "$temp/$name" "Pad/$name"
   rmdir "$temp"
   python3 -B analyze.py "Pad/$name"
   ;;
 *) echo 'Usage: tether.sh launch RUN_NAME GRIDS  or  tether.sh fetch RUN_NAME'; exit 2 ;;
esac
