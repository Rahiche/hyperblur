#!/usr/bin/env python3
"""Recompute tables from raw command-buffer timings. Only the standard library is needed."""
from collections import Counter, defaultdict
import csv
import json
import math
from pathlib import Path
from statistics import mean, median
import sys

directory = Path(sys.argv[1] if len(sys.argv) > 1 else "results")
main = ["HyperBlur", "MPS", "CI"]
variants = ["HyperBlur", "Area", "Short", "Direct", "Precise", "Linear", "MPS"]
controls = main + ["CIHalf", "Box", "Tent"]
cases = [(w, r) for w in (1920, 3840) for r in (16, 32, 64)]
seeds = (731, 293, 947)
batches = ["first/", ""] if (directory/"first").is_dir() else [""]
page = []
emit = page.append


def require(test, message):
    if not test:
        raise ValueError(message)


def pair(values):
    return median(values), sorted(values)[math.ceil(len(values)*0.95)-1]


def timing(values):
    return "%.3f / %.3f" % pair(values)


def label(key):
    return ("1080p" if key[0] == 1920 else "4K") + f" · {key[1]} px"


def load(name, methods, rounds, seed, metric="gpu_ms"):
    result = defaultdict(dict)
    fields = ["edge0", "edge3", "edge5", "edge7"]
    with (directory / (name + ".csv")).open() as f:
        for row in csv.DictReader(f):
            w, h, r, t = map(int, (row["width"], row["height"], row["strength"], row["round"]))
            require(w*9 == h*16 and int(row["seed"]) == seed, name)
            key = w, r
            i = t, row["method"]
            require(i not in result[key], f"duplicate {name} {key} {i}")
            result[key][i] = row
            require(all(math.isfinite(float(row[x])) and float(row[x]) > 0
                        for x in fields+["setting", "gpu_ms", "host_ms"]), name)
            width = mean(float(row[x]) for x in fields)
            require(abs(width / (r*2.563103)-1) < .025, f"{name} unmatched width {width}")
    require(set(result) == set(cases), name)
    groups = {}
    for key in cases:
        rows = result[key]
        require(len(rows) == len(methods)*rounds, f"missing rounds in {name}")
        for i in range(rounds):
            samples = [rows[i,m] for m in methods]
            require(sorted(int(s["position"]) for s in samples) == list(range(len(methods))), name)
            require(len({s["frame"] for s in samples}) == 1, name)
            if i:
                require(rows[i,methods[0]]["frame"] != rows[i-1,methods[0]]["frame"], name)
        for m in methods:
            positions = Counter(rows[i,m]["position"] for i in range(rounds))
            require(set(positions.values()) == {rounds//len(methods)}, f"{name} order imbalance")
            require(len({tuple(rows[i,m][k] for k in fields+["setting"]) for i in range(rounds)}) == 1, name)
        groups[key] = {m: [float(rows[i,m][metric]) for i in range(rounds)] for m in methods}
    return groups


def trial_section(prefix, title):
    launches = [load(f"{b}{prefix}-{seed}", main, 120, seed) for b in batches for seed in seeds]
    emit("## " + title)
    emit("")
    emit("| Image · strength | HyperBlur | MPS Gaussian | Core Image | Speedup | Less GPU time | Paired wins |")
    emit("|---|---:|---:|---:|---:|---:|---:|")
    for key in cases:
        values = {m: [x for launch in launches for x in launch[key][m]] for m in main}
        hb = values["HyperBlur"]
        best = min([values[m] for m in main[1:]], key=median)
        ratio = median(best)/median(hb)
        wins = sum(a < b for a, b in zip(hb, best))
        emit(f"| {label(key)} | " + " | ".join(timing(values[m]) for m in main)
             + f" | {ratio:.3f}× | {(1-1/ratio):.1%} | {wins}/{len(best)} |")
    emit("")
    emit("Each launch below gives HyperBlur and the faster Apple median in ms, followed by their speed ratio.")
    emit("")
    emit("| Image · strength | " + " | ".join(f"{i+1} · {seed}" for i in range(len(batches)) for seed in seeds) + " |")
    emit("|---|" + "---:|"*len(launches))
    for key in cases:
        items = []
        for launch in launches:
            a = median(launch[key]["HyperBlur"])
            b = min(median(launch[key][m]) for m in main[1:])
            items.append(f"{a:.3f} vs {b:.3f} ({b/a:.2f}×)")
        emit(f"| {label(key)} | " + " | ".join(items) + " |")
    emit("")


def extra_section(title, data, methods):
    emit("## " + title)
    emit("")
    emit("| Image · strength | " + " | ".join(methods) + " |")
    emit("|---|" + "---:|"*len(methods))
    for key in cases:
        emit(f"| {label(key)} | " + " | ".join(timing(data[key][m]) for m in methods) + " |")
    emit("")


emit("# Measured timings and quality")
emit("")
emit(f"Each timing is median / nearest-rank p95 in milliseconds. The two main tables pool {len(batches)*360} matched "
     f"rounds per row from {len(batches)*3} independent launches. Speedup divides the lower Apple median by the "
     "HyperBlur median. Paired wins compare the two methods on the same frames. All samples are retained.")
emit("")
emit("See [machine details](machine.txt) and [method and limitations](../README.md).")
if len(batches)>1:
    emit("")
    emit("Launch columns give batch and seed. Only the two main timing tables combine batches. "
         "All secondary results come from the final build.")
emit("")
trial_section("bench", "Full-resolution texture to texture")
trial_section("stream", "Moving Tokyo scene including pan, blur and wipe")
extra_section("Synchronous host time through completion, 60 rounds",
              load("serial", main, 60, 511, "host_ms"), main)
extra_section("GPU time for additional Apple controls, 36 rounds",
              load("controls", controls, 36, 927), controls)
extra_section("GPU time for design alternatives, 49 rounds",
              load("variants", variants, 49, 301), variants)
emit("## Independent image checks")
emit("")
emit("The width columns measure horizontal, vertical and diagonal edges in pixels. Roundness is "
     "the relative range of half-height radii. Motion values are peak changes in 8-bit levels. "
     "The four grating values are fixed, tracked, quarter-step and total range. The final columns "
     "give tracked peak and RMS for the photograph and highlights.")
emit("")
emit("| Filter | px | Widths | Roundness | Gratings | Tokyo | Lights |")
emit("|---|---:|---:|---:|---:|---:|---:|")
quality = json.loads((directory/"quality.json").read_text())
expected = {(r,m) for r in [16,32,64] for m in main+["Area","Short","Linear"]}
require(len(quality) == 18 and {(q["strength"],q["method"]) for q in quality} == expected, "quality count")
for q in quality:
    angle = q["radiusMax"]/q["radiusMin"]-1
    widths = " / ".join(f"{v:.1f}" for v in q["widths"])
    fine = " / ".join(str(q[k]) for k in ["fineStep","fineTracked","quarterStep","fineRange"])
    emit(f'| {q["method"]} | {q["strength"]} | {widths} | {angle:.1%} | {fine} | '
         f'{q["trackedPhotoPeak"]} / {q["trackedPhotoRMS"]:.3f} | '
         f'{q["trackedLightsPeak"]} / {q["trackedLightsRMS"]:.3f} |')
    if q["method"] == "HyperBlur":
        require(all(abs(w/(q["strength"]*2.563103)-1)<.025 for w in q["widths"]), "angular spread")
        require(q["centerError"] < 1 and angle < .025, "contour")
        require(q["rim"][-1] == 0 and all(125 <= x <= 135 for x in q["rim"][:-1]), "edge clamp")
        require(all(q[k]==0 for k in ["reverseStep","rampReversals","rampLostLevels",
                                       "constantError","alphaError"]), "gradient or alpha")
        require(q["rampMaxStep"] == 1, "ramp step")
        require(max(q[k] for k in ["trackedPhotoPeak","trackedLightsPeak","fineStep",
                                     "fineTracked","quarterStep","fineRange"]) <= 2, "motion")
emit("")
emit("All HyperBlur regression checks passed. [Full quality data](quality.json) include ramp, alpha, edge-center and rim tests.")
emit("")
report = "\n".join(page)
print(report)
(directory/"Measurements.md").write_text(report)
