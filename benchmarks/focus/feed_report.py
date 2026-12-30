"""Audit the mobile feed, then regenerate or verify the interactive mobile chart."""

from collections import Counter, defaultdict
from itertools import pairwise, product
import argparse
import json
from pathlib import Path
import sys
from statistics import median

from blend_report import SCREENS
from report import DATA, metrics

ROOT = DATA.parents[2]
sys.path.insert(0, str(ROOT / "benchmarks/ports/gles"))
from video import report as decoder

sys.path.insert(0, str(ROOT / "benchmarks/ports"))
from metal_video import report as metal

IPHONES = {
    "iphone16pro": ((2622, 1206, 120), "Apple A18 Pro GPU", "18.3"),
    "iphonese3": ((1334, 750, 60), "Apple A15 GPU", "26.3"),
}

COMMON = "gpuRows5 gpuThin5 gpuBox5 gpuEngine5 gpuMirror5 gpuClear clear box5"
SOURCES = {
    "feed": COMMON + " gpuCopy5 gpuMinimax5",
    "strip": COMMON + " gpuAll5 gpuStrip5",
}


def check(device, study, *, iphone=None, screen=None, version=None):
    data = json.loads((iphone or DATA / f"{device}-{study}.json").read_text())
    if "error" in data:
        raise ValueError(data["error"])
    w, h, hz = screen if iphone else SCREENS[device]
    assert (data["width"], data["height"]) == (w, h)
    meta = data["feed"]
    if iphone:
        assert data["os"] == "ios" and data["osVersion"]
        if version:
            assert data["osVersion"].startswith("Version " + version + ".")
        assert w > h > 0 and abs(meta["maximumHz"] - hz) < 0.5
        assert 0 < data["refresh"] <= hz + 0.5
        print(data["osVersion"], "display Hz", data["refresh"], "maximum Hz", hz)
    else:
        assert abs(data["refresh"] - hz) < 0.5
        assert abs(meta["requestedHz"] - hz) < 0.5
    quality = meta["quality"]
    assert [r["step"] for r in quality] == [
        0,
        1,
        2,
        3,
        12,
        13,
        14,
        29,
        30,
        31,
        78,
        79,
        80,
        157,
        158,
        159,
    ]
    count = 3 * ((w + 31) // 32 + 4) * ((h + 31) // 32 + 4)
    names = ["rows", "thin", "mirror", "minimax"] + (
        ["all", "strip"] if study == "strip" else []
    )
    qa = {}
    for k in names:
        for r in quality:
            for j, n in [(0, count), (3, count * 5)]:
                peak, total, c = r[k][j : j + 3]
                assert c == n and 0 <= peak <= 255 and peak <= total <= peak * c
        qa[k] = [
            max(x[k][3] for x in quality),
            round(sum(x[k][4] for x in quality) / (count * 5 * len(quality)), 4),
        ]
    methods = SOURCES[study].split()
    cases = set(product((16, 17, 18), methods))
    n = data["samples"]
    runs = data["runs"]
    assert len(runs) == 3 * len(cases) and n == 108
    for i in range(3):
        assert {
            (r["lights"], r["method"])
            for r in runs[i * len(cases) : (i + 1) * len(cases)]
        } == cases
    for m in methods:
        if m.lower().endswith("clear"):
            continue
        calib = data["calibration"][m][-1]["widths"]
        assert (
            len(calib) == 8
            and max(abs(v / (2.563 * s) - 1) for v, s in zip(calib, range(48, 105, 8)))
            < 0.10
        )
        pose = data["pose"][m]
        assert pose["changed"] > pose["pixels"] * 0.04
        assert 0.9 * pose["union"] <= pose["intersection"] <= pose["union"]
    seen = set()
    stats = {l: defaultdict(list) for l in (16, 17, 18)}
    for r in runs:
        assert (r["width"], r["height"]) == (w, h)
        if iphone:
            assert r["thermal"] in range(4) and 0 < r["reportedHz"] <= hz + 0.5
        assert (
            r["continuous"] and r["count"] == 8 and r["maxRings"] > r["minRings"] >= 50
        )
        assert len(r["bank"]) == (0 if r["method"].lower().endswith("clear") else 5)
        for k in ("frames", "vsync", "ui", "raster", "total"):
            assert len(r[k]) == n and min(r[k]) >= 0
        assert all(a < b for k in ("frames", "vsync") for a, b in pairwise(r[k]))
        assert seen.isdisjoint(r["frames"])
        seen.update(r["frames"])
        times = metrics(r, hz) + [median(r["total"]) / 1000]
        stats[r["lights"]][r["method"]].append([round(v, 4) for v in times])
    print(
        device,
        study,
        (w, h),
        hz,
        "thermal",
        dict(Counter(r["thermal"] for r in runs)),
        "atlas peak, MAE",
        qa,
    )
    for m in methods:
        print(
            f"{m:14}",
            " | ".join(
                " ".join(f"{median(v):6.2f}" for v in list(zip(*stats[l][m]))[:3])
                for l in stats
            ),
        )
    return dict(
        size=[w, h, hz],
        qa=qa,
        stats=stats,
        thermal=sorted(set(r["thermal"] for r in runs)),
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--iphone", type=Path, help="Check a separate iOS game-loop result")
    parser.add_argument("--study", choices=SOURCES)
    parser.add_argument("--screen", type=int, nargs=3, metavar=("WIDTH", "HEIGHT", "MAX_HZ"))
    args = parser.parse_args()
    if args.iphone or args.study or args.screen:
        if not (args.iphone and args.study and args.screen) or args.write:
            parser.error("Use --iphone, --study and --screen together without --write")
        print("Each load shows app fps, median build ms and median raster ms.")
        check("iphone", args.study, iphone=args.iphone, screen=args.screen)
        sys.exit(0)
    video = decoder.verify()
    feed = {d: {s: check(d, s) for s in SOURCES} for d in decoder.DEVICES}
    for device, (screen, gpu, version) in IPHONES.items():
        video[device] = {}
        for trial in ("a", "b", "cells-a", "cells-b"):
            path = DATA.parent / "metal-video" / f"{device}-{trial}.json"
            result = metal.report(path)
            assert result["gpu"] == gpu and result["os"].startswith("Version " + version + ".")
            assert ("differences" in result) == trial.startswith("cells-")
            video[device][trial] = result
        feed[device] = {}
        for study in SOURCES:
            path = DATA / f"{device}-{study}.json"
            feed[device][study] = check(device, study, iphone=path, screen=screen, version=version)
    for trial in ("a", "b"):
        result = metal.report(DATA.parent / "metal-video" / f"m3-cells-{trial}.json")
        assert result["gpu"] == "Apple M3" and "differences" in result
    result = (
        "window.hbStream = "
        + json.dumps(dict(video=video, feed=feed), separators=(",", ":"))
        + ";\n"
    )
    dest = ROOT / "docs/stream-data.js"
    if args.write:
        dest.write_text(result)
    else:
        assert dest.read_text() == result
