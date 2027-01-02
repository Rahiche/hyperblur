#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d=$1
out=$2
if [[ ! -f "$d/ij.jar" ]]; then
    curl -fsSL --retry 2 -o "$d/ij.jar" https://repo.maven.apache.org/maven2/net/imagej/ij/1.54p/ij-1.54p.jar
fi
if [[ ! -f "$d/Accurate_Gaussian_Blur.java" ]]; then
    curl -fsSL --retry 2 -o "$d/Accurate_Gaussian_Blur.java" https://imagej.net/ij/plugins/download/Accurate_Gaussian_Blur.java
fi
echo "2e1a09961dfb41cee66ddc821b2577a41a072566ce45a49bae69267099741e20  $d/ij.jar" | shasum -a 256 -c - >&2
echo "f98e408848db6e135abf5056da07cf2e4d8f9b93075816b9e700da8573e886be  $d/Accurate_Gaussian_Blur.java" | shasum -a 256 -c - >&2
PYTHONPATH=../challenge:.. "${PYTHON:-python3}" -B - "$d" <<'PY'
from inputs import NAMES,photo
import sys
from pathlib import Path
d=Path(sys.argv[1])
with (d/"java.txt").open('w') as f:
    for name in NAMES:
        photo(d,name)[:,:,[2,1,0,3]].tofile(d/(name+'.in'))
        print(name,file=f)
PY
javac -encoding ISO-8859-1 -cp "$d/ij.jar" -d "$d" "$d/Accurate_Gaussian_Blur.java" AccurateBench.java
java -Xmx2g -XX:ActiveProcessorCount=1 -XX:+UseSerialGC -Djava.awt.headless=true -Xbatch -cp "$d:$d/ij.jar" AccurateBench "$d" > "$out/java.csv"
