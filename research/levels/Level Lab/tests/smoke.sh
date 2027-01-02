#!/bin/bash
# Test-only copy. Use an already booted, disposable iOS simulator.
set -eu
root=$(cd "$(dirname "$0")"/..; pwd)
cd "$1"
cp "$root/build.sh" .
ditto "$root/Source" Source
python3 - <<'PY'
from pathlib import Path
p=Path("Source/App/Renderer.swift")
s=p.read_text()
pos=s.index('ui.renderer = self')+len('ui.renderer = self')
s=s[:pos]+'''
    DispatchQueue.main.asyncAfter(deadline:.now()+1.5) {
        ui.choice=1
        ui.photo=1
        ui.hand=SIMD2(0.5,0.2)
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+2.5){ui.choice=2}
    DispatchQueue.main.asyncAfter(deadline:.now()+4.0){ui.choice=3}
    DispatchQueue.main.asyncAfter(deadline:.now()+5.5){ui.choice=2;ui.benchmark()}
''' + s[pos:]
p.write_text(s.replace("96, false, nil, false","6, false, nil, false"))
PY
./build.sh sim >test-sim.log 2>&1
id=$2
xcrun simctl install "$id" "$LAB_BUILD/Build/Products/Release-iphonesimulator/Level Lab iOS.app"
xcrun simctl launch --terminate-running-process "$id" org.hyperblur.LevelLab
for i in 1 2 3 4 5;do
  sleep 2
  xcrun simctl io "$id" screenshot "test$i.png"
  sips -Z 800 "test$i.png" --out "state$i.png" >/dev/null
done
