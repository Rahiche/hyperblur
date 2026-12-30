"""Validate the live mobile breakdown and two transition studies, session by session."""

import sys
import json
from collections import Counter, defaultdict
from itertools import pairwise
from statistics import median

from report import DATA, SIZES, metrics

COMMON = "gpuBox5 gpuClear gpuEngine5 box5 clear"
BREAKDOWN = (COMMON + " engine5 mid5").split()
TRANSITION = COMMON + " gpuProject5 gpuCenter5 gpuQuad5 gpuCopy5"
FIRST = (TRANSITION + " gpuMinimax5 engine5 project5").split()
REPEAT = (TRANSITION + " gpuDirect5").split()
SCREENS = dict(SIZES, pixel7=(2264, 1080, 90), a05s=(2400, 1080, 90))
STUDIES = {
    "breakdown": ("pixel", "galaxy"),
    "blend": ("pixel", "galaxy"),
    "repeat": ("a05s",),
    "confirm": ("pixel", "pixel7", "galaxy", "a05s", "mac"),
}


def check_quality(data, second):
    b = data["blend"]
    w, h = int(data["width"]), int(data["height"])
    assert b["grid"] == [(w + 31) // 32 + 4, (h + 31) // 32 + 4]
    sets = [
        ("wipe", b, "style0"),
        ("random", b, "style2"),
        ("bars", b["stress"], "style1"),
    ]
    methods = ["project", "center", "quad"]
    if second:
        methods.append("direct")
        sets.extend([("motion", b, "adjacent"), ("fine", b["fine"], "adjacent")])
    print("  setup incl. first readback, ms", b["setupUs"] / 1000)
    for label, group, key in sets:
        rows = group[key]
        assert len(rows) == (32 if key == "adjacent" else 12)
        size = 3 * group["grid"][0] * group["grid"][1]
        scores = []
        for m in methods:
            for suffix, factor in [("", 1), ("Atlas", 5)]:
                for i, r in enumerate(rows):
                    peak, total, sq, step, n = r[m + suffix]
                    assert n == size * factor and 0 <= peak <= 255 and 0 <= step <= 510
                    assert peak <= total <= peak * n and total <= sq <= peak * total
                    assert i or step == 0
            samples = [r[m + "Atlas"] for r in rows]
            mae = sum(r[1] for r in samples) / sum(r[-1] for r in samples)
            scores.append(
                f"{m} {max(r[0] for r in samples)}/{mae:.3f}/{max(r[3] for r in samples)}"
            )
        print(f"  {label} peak/MAE/peak change  " + ", ".join(scores))


def summarize(device, study):
    a = json.loads((DATA / f"{device}-{study}.json").read_text())
    w, h, hz = SCREENS[device]
    assert (w, h) == (a["width"], a["height"]) and abs(hz - a["refresh"]) < 0.5
    second = study in ("confirm", "repeat")
    diagnostic = study == "breakdown"
    methods = BREAKDOWN if diagnostic else REPEAT if second else FIRST
    n, reps = (
        (100, 3)
        if diagnostic
        else (180, 3)
        if not second
        else (140, 3)
        if device == "mac"
        else (240, 5)
    )
    assert a["samples"] == n
    keys = {
        (load, m)
        for load in ([12, 13, 14, 15] if diagnostic else [0])
        for m in methods
        if not (load >= 14 and m == "mid5")
    }
    assert len(a["runs"]) == reps * len(keys)
    for j in range(reps):
        chunk = a["runs"][j * len(keys) : (j + 1) * len(keys)]
        assert {(r["lights"], r["method"]) for r in chunk} == keys
    print(
        device,
        study,
        w,
        h,
        hz,
        "thermal codes",
        dict(Counter(r["thermal"] for r in a["runs"])),
    )
    for m in methods:
        if m.lower().endswith("clear"):
            continue
        widths = a["calibration"][m][-1]["widths"]
        assert len(widths) == 8
        assert (
            max(abs(x / (2.563 * s) - 1) for x, s in zip(widths, range(48, 105, 8)))
            < 0.10
        )
        pose = a["pose"][m]
        assert 0.90 * pose["union"] <= pose["intersection"] <= pose["union"]
        assert pose["changed"] > pose["pixels"] * 0.04
    if not diagnostic:
        check_quality(a, second)
    results = defaultdict(list)
    chart = {}
    seen = set()
    for r in a["runs"]:
        m, load = r["method"], r["lights"]
        assert (r["width"], r["height"]) == (w + (384 if load >= 14 else 0), h)
        assert r["count"] == 8 and r["maxRings"] > r["minRings"] >= 50
        assert r["continuous"] and len(r["bank"]) == (
            0 if m.lower().endswith("clear") else 5
        )
        for k in ["frames", "vsync", "ui", "raster", "total"]:
            assert len(r[k]) == n and min(r[k]) >= 0
        for k in ["frames", "vsync"]:
            assert all(a < b for a, b in pairwise(r[k]))
        assert not seen.intersection(r["frames"])
        seen.update(r["frames"])
        row = metrics(r, hz)
        if diagnostic:
            assert r["viewport"] == [w, h] and len(r["cost"]) == n
            assert all(len(v) == 3 and min(v) >= 0 for v in r["cost"])
            row.extend(median(v) / 1000 for v in list(zip(*r["cost"]))[:2])
        elif device != "mac":
            assert abs(r["observedHz"] - hz) < 0.5 and abs(r["reportedHz"] - hz) < 0.5
        results[load, m].append(row)
    print(
        "  load method     fps  UI50 raster50 raster95 total95 long-gap% [source shapes]"
    )
    for (load, m), rows in sorted(results.items()):
        print(f"  {load} {m:12s}", *(f"{median(col):.3f}" for col in zip(*rows)))

        if second and m.startswith("gpu"):
            chart[m] = [[round(v, 3) for v in r] for r in rows]
    if second:
        return dict(
            width=w,
            height=h,
            hz=hz,
            thermal=sorted({r["thermal"] for r in a["runs"]}),
            samples=n,
            methods=chart,
        )


if __name__ == "__main__":
    chart = {}
    for study, devices in STUDIES.items():
        for device in devices:
            values = summarize(device, study)
            if values:
                chart[device + ("-repeat" if study == "repeat" else "")] = values
    path = DATA.parents[2] / "docs/blend-data.js"
    text = (
        "// Generated by benchmarks/focus/blend_report.py\nwindow.hbBlend = "
        + json.dumps(chart, indent=1)
        + ";\n"
    )
    if "--write" in sys.argv:
        path.write_text(text)
    else:
        assert path.read_text() == text, "Regenerate the transition chart with --write"
