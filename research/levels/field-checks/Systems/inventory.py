"""Check source-to-data consistency. Hash all external inputs for this review."""
import sys,hashlib,csv
from pathlib import Path
base=Path(sys.argv[1]).resolve()
paths=[]
def read(relative):
    paths.append(relative)
    return (base/relative).read_bytes()
def digest(data):
    return hashlib.sha256(data).hexdigest()
paths=['Research/Methods.md','Research/Findings.md','Research/Buffered.md','Research/Compact.md','Research/Proof.md','Research/Storage.md','Research/prediction.md','Research/halfplan.md']
expected=list(csv.reader(read('Research/bank.csv').decode().splitlines()))
for src in ['Research/Source/App','Research/FirstBuild','Research/Half/App','Live/Source/App','Archive/probeFields']:
    embedded=read(src+'/Audit.swift').decode().split('"""')[1].split()
    assert list(csv.reader(embedded))==expected
    print(src,'matches bank.csv')
    paths.extend(str(f.relative_to(base)) for f in (base/src).glob('*.swift'))
    paths.append(src+'/Blur.metal')
assert read('Research/Source/App/Blur.metal')==read('Archive/probeFields/Blur.metal')
assert read('Research/Half/App/Blur.metal')==read('Live/Source/App/Blur.metal')
print('Identical Metal source between corresponding offscreen and live implementations')
for p in ['Research/Results/*/timings.csv','Research/Results/*/meta.txt','Research/Results/*/checks.csv','Research/Results/*/done.txt','Live/Pad/*/frames.csv','Live/Pad/*/blocks.csv','Live/Pad/*/device.txt','Live/Pad/*/status.txt']:
    paths.extend(str(f.relative_to(base)) for f in base.glob(p))
with open('inputs.sha256','w') as out:
    for p in sorted(set(paths)): print(digest((base/p).read_bytes()),' '+p,file=out)
print(len(set(paths)),'external files in inputs.sha256')
