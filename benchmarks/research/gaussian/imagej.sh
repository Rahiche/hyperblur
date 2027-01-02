#!/bin/bash
set -eu
cd "$(dirname "$0")"
d=${1:?pass build directory}
py=${PYTHON:-python3}
if [[ ! -f "$d/ij.jar" ]]; then
    curl -fsSL --retry 2 -o "$d/ij.jar" https://repo.maven.apache.org/maven2/net/imagej/ij/1.54p/ij-1.54p.jar
fi
echo "2e1a09961dfb41cee66ddc821b2577a41a072566ce45a49bae69267099741e20  $d/ij.jar" | shasum -a 256 -c - >&2
"$py" -B - "$d" <<'PY'
from bench import load,items
import sys
from pathlib import Path
home=Path(sys.argv[1])
with open(home/'sizes.txt','w') as f:
    for name,w,h,_ in items('kodak'):
        x=load(home,name)
        x[:,:,[2,1,0,3]].tofile(home/(name+'.bin'))
        print(name,x.shape[1],x.shape[0],file=f)
PY
javac -cp "$d/ij.jar" -d "$d" ../../cpu/photos/contenders/PhotoBlur.java IJBench.java
java -XX:ActiveProcessorCount=1 -XX:+UseSerialGC -Djava.awt.headless=true -Xbatch -cp "$d:$d/ij.jar" IJBench "$d"
