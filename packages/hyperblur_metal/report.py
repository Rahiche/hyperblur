"""Summarize complete release runs of the Flutter example with no dependencies."""
from collections import Counter, defaultdict
from math import ceil, isfinite
from pathlib import Path
from statistics import median
import sys

out = Path(sys.argv[1])
runs = sorted(out.glob("run-*.txt"))
assert runs, "No study runs"
cases = [(w, s) for w in [1920, 3840] for s in [16, 32, 64]]
native = ("hyperBlur", "mps", "coreImage")
samples = defaultdict(list)
per_run = defaultdict(list)
upload = defaultdict(list)
matching = {}
devices = set()
for path in runs:
    text = path.read_text().splitlines()
    assert text[-1] == "FINISHED", path
    assert sum(t.startswith("COLOR ") for t in text) == 1
    assert sum(t.startswith("EDGE ") for t in text) == 3
    assert sum(t.startswith("GRATING ") for t in text) == 4
    times, slots = defaultdict(dict), defaultdict(Counter)
    for line in text:
        cells = line.split()
        if cells[0] == "DEVICE":
            devices.add(" ".join(cells[1:]))
        if cells[0] == "UPLOAD":
            upload[int(cells[1])].append(int(cells[2]) / 1000)
        if cells[0] not in ("FRAME", "CANVAS", "MATCH"):
            continue
        case = int(cells[1]), int(float(cells[2]))
        if cells[0] == "MATCH":
            matching[case] = tuple(map(float, cells[3:]))
            continue
        if cells[0] == "FRAME":
            method = cells[5]
            slots[case, method][int(cells[4])] += 1
            values = {method: float(cells[6]), method+"Wall": float(cells[7])}
        else:
            values = {cells[4]: int(cells[5]) / 1000}
        for key, ms in values.items():
            assert isfinite(ms) and ms > 0
            times[case,key][int(cells[3])] = ms
            samples[case,key].append(ms)
    for case in cases:
        for key in native + ("engine", "shader"):
            n = 60 if key in native else 40
            assert set(times[case,key]) == set(range(n)), (case,key)
            if key in native:
                assert slots[case,key] == {0:20,1:20,2:20}
            per_run[case,key].append(median(times[case,key].values()))

assert len(devices) == 1
lines = []
add = lines.append
def pair(case, name):
    v = sorted(samples[case,name])
    return f"{median(v):.3f} / {v[ceil(.95*len(v))-1]:.3f}"

def fmt(case):
    return f"{case[0]}×{case[0]*9//16} | {case[1]}"

add("# HyperBlur in Flutter")
add(f"\n{devices.pop()} · {len(runs)} separate release launches · [Environment](environment.txt) · [Rendered comparison](preview.png)")
add("\n## Native textures")
add("\nMedian / p95 in ms pooled across launches. Every method gets the same pan and full-size BGRA8 output at each step. Each launch warms up for 12 frames and measures 60 per method per case. The savings compare median GPU time against the faster of MPS and GPU Core Image in each case. Positive means less time for HyperBlur.")
add("\n| Output | Strength | HyperBlur GPU | MPS GPU | CI GPU | Savings | Savings by run |")
add("|---|---:|---:|---:|---:|---:|---|")
for case in cases:
    h, m, c = (median(samples[case,k]) for k in native)
    changes = ", ".join(f"{1-a/min(b,d):.1%}" for a,b,d in zip(*(per_run[case,k] for k in native)))
    cols = " | ".join(pair(case,k) for k in native)
    add(f"| {fmt(case)} | {cols} | {1-h/min(m,c):.1%} | {changes} |")
add("\n### Dart request through texture notification")
add("\nWall duration in ms including the GPU work, dispatch and reply. Presentation, decoding and initial source upload are outside these measurements.")
add("\n| Output | Strength | HyperBlur | MPS | CI |")
add("|---|---:|---:|---:|---:|")
for case in cases:
    cols = " | ".join(pair(case,k+"Wall") for k in native)
    add(f"| {fmt(case)} | {cols} |")
add("\nMedian one-time setup from a decoded Flutter image through the first rendered texture, with the Metal engine already initialized, took " +
    " and ".join(f"{median(upload[w]):.2f} ms at {w}×{w*9//16}" for w in sorted(upload)) + ".")
add("\n## Flutter canvas")
add("\nSeparate wall-clock experiment. Each method alternates two photos and creates a full-size output, followed by a dependent one-pixel readback. Each launch includes 8 warmups and 40 frames per condition. The test includes Dart recording and synchronization. It excludes child capture, display and texture delivery. The numbers below cannot be compared directly to either table above.")
add("\nThe engine sigma is adjusted until the measured 10–90% edge widths match within 3.5%. Calibration values below come from the last launch. Both timings show median / p95 in ms.")
add("\n| Output | Strength | Engine sigma | Widths shader / engine (px) | Shader | ImageFilter.blur |")
add("|---|---:|---:|---:|---:|---:|")
for case in cases:
    target, engine, spread = matching[case]
    add(f"| {fmt(case)} | {engine:.2f} | {target:.2f} / {spread:.2f} | {pair(case,'shader')} | {pair(case,'engine')} |")
add("\n## Validation")
add("\nAll launches passed the hard checks for edge spread on odd-sized inputs, changed offsets, premultiplied color at the borders and moving stripe patterns. See each log for widths, extrema and all frame times. Study details are in the [package notes](../../README.md).")
add("\n" + " · ".join(f"[{p.stem}]({p.name})" for p in runs))
(out/"REPORT.md").write_text("\n".join(lines)+"\n")
