#!/bin/bash
set -eu
mkdir -p "${1:?pass an external directory}/kodak"
cd "$1/kodak"
for name in kodim0{1..9}.png kodim1{0..9}.png kodim2{0..4}.png; do
  if [[ ! -f "$name" ]]; then
    curl -fsSL --retry 2 --max-time 45 -o "$name.part" "https://r0k.us/graphics/kodak/kodak/$name"
    mv "$name.part" "$name"
  fi
done
shasum -a 256 kodim*.png
