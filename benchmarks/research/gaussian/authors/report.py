"""Aggregate timings by medians per scene, with rows available for independent checks."""

import csv
import statistics
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

d = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("results")


def read(name):
    return list(csv.DictReader((d / (name + ".csv")).open()))


def filterby(rows, **fields):
    return [r for r in rows if all(r[k] == v for k, v in fields.items())]


def totals(rows, key):
    return sum(int(z[key]) for z in rows)


def groupmed(rows, field="ms", index="case"):
    samples = defaultdict(list)
    for r in rows:
        samples[r[index]].append(float(r[field]))
    return {k: statistics.median(v) for k, v in samples.items()}


def med(vals):
    return statistics.median(vals.values())


def time(name, modes=None):
    rows = read(name)
    gr = {}
    for m in modes or sorted({r["mode"] for r in rows}):
        selection = filterby(rows, mode=m)
        vals = groupmed(selection)
        gr[m] = vals
        t = [float(r["ms"]) for r in selection]
        print(
            f"{name:18s} {m:8s} {len(t):3d}  {med(vals):9.3f} {np.percentile(t, 95):9.3f} {max(t):9.3f}"
        )
    return gr


print("file               mode       n     median       p95       max  (ms)")
for seed in [13363, 77719]:
    time(f"main_{seed}")
print("Main experiments, paired within each launch")
for seed in [80543, 61051]:
    n = f"normalized_{seed}"
    data = time(n)
    for m in ["old", "32", "43", "49", "ass384"]:
        ratios = np.array([data[m][k] / data["47"][k] for k in data[m]])
        print(
            f"  {m}/47 med {np.median(ratios):.4f} min {min(ratios):.4f} max {max(ratios):.4f}"
        )
    for k in sorted(data["47"]):
        print(
            "  ",
            k,
            "old / 47 / 49",
            *(round(data[m][k], 3) for m in ["old", "47", "49"]),
        )
    counts = []
    for m in ["47", "49"]:
        a = filterby(read(n), trial="0", mode=m)
        fields = ["first", "second", "third", "full", "enhanced"]
        counts.append([totals(a, f) for f in fields])
        print("  ", m, dict(zip(fields, counts[-1])))
    assert counts[0][:3] == counts[1][:3]
    time("witness_" + str(seed))
    cap = time("caps_" + str(seed))
    print("   stress by pattern", cap["47"])
for f in [
    "cvall",
    "external",
    "hd2",
    "cvgauss",
    "crop2",
    "small",
    "sweep",
    "repeat_97461",
    "repeat_56731",
    "final_23719",
    "final_83429",
]:
    time(f)
for seed in [642317, 171431]:
    name = "last_" + str(seed)
    a = time(name)
    for m in ["old", "47", "57", "fft"]:
        z = [a[m][n] / a["55"][n] for n in a["55"]]
        print("paired", m, "/55", np.median(z), min(z), max(z))
    for k in sorted(a["55"]):
        print(
            k,
            "old / 55 / 57 / fft",
            *[round(a[m][k], 3) for m in ("old", "55", "57", "fft")],
        )
    for m in ["55", "57"]:
        b = filterby(read(name), trial="0", mode=m)
        print(
            m,
            {f: totals(b, f) for f in ["first", "second", "third", "full", "enhanced"]},
        )
    for k in a["55"]:
        b = [
            r
            for r in filterby(read(name), trial="0", case=k)
            if r["mode"] in ("55", "57")
        ]
        assert len(b) == 2 and all(
            b[0][f] == b[1][f] for f in ["first", "second", "third", "enhanced", "sha"]
        )
    time("allten_" + str(seed))
    caps = time("fallback_" + str(seed))
    print("    dense", caps["55"])
for f in ["edge_93239", "edge_27761", "hd3", "crop3"]:
    time(f)
for f in ["cutoff", "jump", "blind", "thin", "thin2", "finalstrokes"]:
    a = read(f)
    print(
        "strokes",
        f,
        len({z["sha"] for z in a}),
        {
            m: totals(filterby(a, mode=m), "wrong")
            for m in sorted({r["mode"] for r in a})
        },
    )
print("Halide, ms. Setup / first realization including compilation / core / total")
for m in ["stock", "stockpad", "tileAuto", "loop3", "loop9", "loop9b", "tile9"]:
    a = read(m)
    keep = [r for r in a if int(r["trial"]) >= 0]
    assert len(keep) == 4 * len({r["scene"] for r in a})
    print(
        m,
        a[0]["setup_ms"],
        a[0]["realize_ms"],
        *[
            round(med(groupmed(keep, k, "scene")), 3)
            for k in ["realize_ms", "total_ms"]
        ],
    )
qual = read("quality")
print(
    "Independent RGB quality. Cases / channel values / byte differences / misses / peak / perimeter misses / worst probe error"
)
for g in ["main", "hard", "external", "small", "stress"]:
    for m in sorted({r["mode"] for r in filterby(qual, group=g)}):
        a = filterby(qual, group=g, mode=m)
        width = sum(3 * int(r["width"]) * int(r["height"]) for r in a)
        assert max(float(r["probes"]) for r in a) < 1e-9
        if m in ["47", "55"] and g != "stress":
            assert all(r["reference"] == r["actual"] for r in a)
        print(
            g,
            m,
            len(a),
            width,
            totals(a, "diff"),
            totals(a, "misses"),
            round(max(float(r["peak"]) for r in a), 12),
            totals(a, "perimeter"),
            format(max(float(r["probes"]) for r in a), ".2g"),
        )
        if m in ["ass0", "ass384"]:
            print("   inner 3072x1392", totals(a, "interior_diff"))
print(
    "Paired picture hashes checked in score.py, including fallback and every prior witness."
)
for f in [
    "variants",
    "transfer",
    "held",
    "retest",
    "fresh",
    "weak",
    "normalizedweak",
    "newweak",
]:
    a = filterby(read(f), group="variant")
    m = sorted({r["mode"] for r in a})
    print(
        f,
        len(a) // len(m),
        "center errors",
        {v: totals(filterby(a, mode=v), "wrong") for v in m},
    )
for version in ["", "55"]:
    print("Version", version or "47")
    photos = read("regression" + version)
    assert len(photos) == 304 and totals(photos, "diff") == 0
    print(
        "Other photo cases",
        len(photos),
        sum(3 * int(r["width"]) * int(r["height"]) for r in photos),
        "diff",
        totals(photos, "diff"),
        "fallback",
        sum(r["enhanced"] == "-1" for r in photos),
    )
    a = read("full" + version)
    assert len(a) == 450 and len({r["source"] for r in a}) == 450
    print(
        "Full variation images. Cases / red values / selected errors / all errors / failed frames / peak / fallbacks"
    )
    for g in ["variants", "held", "fresh", "weak", "newweak", "all"]:
        q = filterby(a, group=g) if g != "all" else a
        print(
            g,
            len(q),
            sum(int(r["width"]) * int(r["height"]) for r in q),
            totals(q, "target_wrong"),
            totals(q, "diff"),
            sum(int(r["diff"]) > 0 for r in q),
            max(float(r["peak"]) for r in q),
            sum(r["enhanced"] == "-1" for r in q),
        )
