#!/bin/bash
set -eu
dir=${1:?pass the build directory}
mkdir -p "$dir/berkeley"
file=$dir/BSR_bsds500.tgz
if [[ ! -f "$file" ]]; then
  curl -fsSL --retry 2 -o "$file.part" "https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/grouping/BSR/BSR_bsds500.tgz"
  mv "$file.part" "$file"
fi
echo "97e49d31764f3912f0c4122707d53062ac9e783ba0f095e447a4d53c1a41af8e  $file" | shasum -a 256 -c - >&2
tar -xzf "$file" -C "$dir/berkeley" --strip-components 5 'BSR/BSDS500/data/images/test/*.jpg'
cd "$dir/berkeley"
shasum -a 256 *.jpg
