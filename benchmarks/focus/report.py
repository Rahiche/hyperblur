"""Validate live frame samples and print independent session summaries."""

import bisect
import json
import math
from collections import Counter, defaultdict
from itertools import pairwise, product
from statistics import median

from build import DATA

SIZES = {
    "mac-1920": (1920, 1080, 60),
    "mac-3840": (3840, 2160, 60),
    "mac": (3840, 2160, 60),
    "pixel": (2142, 960, 120),
    "galaxy": (2343, 1080, 90),
}
BASIC = ("atlas", "dense", "strips", "engine", "backdrop", "small")
LONG = ("atlas", "dense", "engine", "grid", "small")
OVERLAP = ("motion5", "box5", "tent5", "clear")
FAMILIES = ("box5", "gauss5", "engine5", "box7", "engine7", "fit5")
MATERIAL = (
    "gpuBox5",
    "box5",
    "gpuBox7",
    "gpuBoxGrid",
    "boxGrid",
    "gpuSparse5",
    "gpuClear",
    "clear",
)
BILINEAR = ("fit5", "box5", "log7", "box7", "grid", "boxGrid", "sparse5", "clear")
CONTINUOUS = ("fit4", "log5", "fit5", "log7", "fit7", "sparse5", "grid", "clear")
LOAD = ("atlas", "dense", "engine", "small")


def p95(seq):
    return sorted(seq)[math.ceil(0.95 * len(seq)) - 1]


def metrics(row, refresh):
    v = row["vsync"]
    gaps = [b - a for a, b in pairwise(v)]
    return [
        1e6 * len(gaps) / (v[-1] - v[0]),
        median(row["ui"]) / 1000,
        median(row["raster"]) / 1000,
        p95(row["raster"]) / 1000,
        p95(row["total"]) / 1000,
        100 * sum(dt > 1.5e6 / refresh for dt in gaps) / len(gaps),
    ]


def base(m):
    if m.startswith("gpu"):
        return m[3].lower() + m[4:]
    return m


def level_count(method):
    m = base(method)
    return 0 if m == "clear" else 8 if m in ("grid", "boxGrid") else int(m[-1])


def summarize(device, study=""):
    name = device + study
    data = json.loads((DATA / f"{name}.json").read_text())
    w, h, hz = SIZES[device]
    assert (data["width"], data["height"]) == (w, h) and abs(data["refresh"] - hz) < 0.1
    load = study == "-load"
    families = study == "-families"
    paired = families or study == "-paired"
    material = study == "-material"
    overlap = study == "-overlap"
    linear = overlap or families or material or study == "-bilinear"
    continuous = linear or study == "-continuous"
    methods = (
        OVERLAP
        if overlap
        else FAMILIES
        if families
        else MATERIAL
        if material
        else BILINEAR
        if linear
        else CONTINUOUS
        if continuous
        else LOAD
        if load
        else LONG
        if study
        else BASIC
    )
    n = 200 if paired else 240 if continuous else 450 if study == "-extended" else 100
    repeats = (
        4
        if paired
        else 3
        if continuous or study == "-extended" or device.startswith("mac")
        else 2
    )
    expected = Counter(
        {
            k: repeats
            for k in product(
                [8] if study else [1, 8],
                [0, 2, 4, 8] if load else [0],
                methods,
                [False, True] if paired else [True],
            )
        }
    )
    assert data["samples"] == n
    groups = defaultdict(list)
    prev = -1
    for r in data["runs"]:
        assert (r["width"], r["height"]) == (w, h)
        assert 50 <= r["minRings"] < r["maxRings"] <= 100
        if continuous:
            assert r["continuous"]
            m = r["method"]
            bank = r["bank"]
            if linear:
                assert r["linear"] == base(m).startswith(
                    ("box", "engine", "gauss", "motion", "tent")
                )
            assert len(bank) == (level_count(m) if r.get("enabled", True) else 0)
            if bank:
                assert (
                    bank[0] == 48
                    and bank[-1] == 104
                    and all(a < b for a, b in pairwise(bank))
                )
        for key in ["vsync", "frames", "ui", "raster", "total"]:
            seq = r[key]
            assert len(seq) == n and min(seq) > 0
            if key in ("vsync", "frames"):
                assert all(a < b for a, b in pairwise(seq))
        assert prev < r["first"] <= r["frames"][0] - 24
        prev = r["frames"][-1]
        k = (r["count"], r["lights"], r["method"], r["enabled"] if paired else True)
        groups[k].append(metrics(r, hz))
    assert {k: len(v) for k, v in groups.items()} == expected
    print(f"\n{name}  {w}x{h}  {hz} Hz   {repeats} x {n} frames per condition")
    print(
        "levels lights method enabled  fps   UI ms  raster ms  p95 raster  p95 span  long gaps %"
    )
    for key, rows in sorted(groups.items()):
        if continuous:
            m = key[2]
            k = level_count(m)
            key = (k, *key[1:])
        print(*key, *(f"{median(v):.2f}" for v in zip(*rows)))
    if paired:
        diffs = defaultdict(list)
        for a, b in zip(data["runs"][::2], data["runs"][1::2]):
            assert a["method"] == b["method"] and a["enabled"] != b["enabled"]
            m = a["method"]
            assert a["enabled"] == (len(diffs[m]) % 2 == 0)
            on, off = (a, b) if a["enabled"] else (b, a)
            diffs[m].append((median(on["raster"]) - median(off["raster"])) / 1000)
        for m, vals in sorted(diffs.items()):
            print(
                f"{m} paired raster delta {median(vals):.3f} ms ({median(vals) * hz / 10:.1f}% of interval)",
                [round(t, 3) for t in vals],
            )
    assert set(data["calibration"]) == set(methods)
    probes = set(methods) - {"clear", "gpuClear"}
    if families:
        for suffix in ("5", "7"):
            banks = [
                row["bank"]
                for row in data["runs"]
                if row["enabled"]
                and row["method"] in ("box" + suffix, "engine" + suffix)
            ]
            assert len(banks) == 2 * repeats and all(b == banks[0] for b in banks)
    if overlap:
        assert set(data["tracking"]) == probes
        for m, pairs in data["tracking"].items():
            assert len(pairs) == 3 and all(
                len(pair) == 2 and 0 <= min(pair) <= max(pair) <= 255 for pair in pairs
            )
            delta = [abs(a - b) for a, b in pairs]
            print(f"{m} tracking differences {delta} · samples {pairs}")
            if m == "box5":
                assert 28 <= delta[0] <= 34
            else:
                assert max(delta) <= 13 and min(delta[1:]) >= 6
    if material or families or overlap:
        assert set(data["pose"]) == probes
        for m, pose in data["pose"].items():
            n, union, common = pose["pixels"], pose["union"], pose["intersection"]
            assert n == len(range(3, w, 6)) * len(range(h // 8, h * 7 // 8, 6))
            assert 0 < common <= pose["changed"] <= union <= n
            error = pose["rgbError"] / (3 * n)
            print(
                f"{m} pose changed {100 * pose['changed'] / n:.2f}%, IoU {100 * common / union:.2f}%, RGB MAE {error:.3f}"
            )
            assert (
                0.04 < pose["changed"] / n < 0.20
                and common / union > 0.90
                and 0 <= error < 3
            )

    assert set(data["textures"]) == (
        set() if (paired and not families) or load else probes
    )
    for m in methods:
        if base(m) == "clear":
            assert not data["calibration"][m]
            continue
        record = data["calibration"][m][-1]
        widths = record["widths"]
        assert len(widths) == len(record["settings"]) == len(record["profiles"]) == 8
        assert all(
            len(p) == 151 and p[0] < 25 and p[-1] >= 230 for p in record["profiles"]
        )
        err = max(abs(x / ((48 + 8 * i) * 2.5631) - 1) for i, x in enumerate(widths))
        assert err < 0.15, (m, widths, err)
        print(f"{m} worst edge width error {100 * err:.2f}%", end="")
        if m in data["textures"]:
            arr = data["textures"][m]
            assert len(arr) == 8 and all(len(t) == 8 for t in arr)
            for i, target in enumerate([8, 16]):
                values = [pair[i] for shift in arr for pair in shift]
                assert 0 <= min(values) <= max(values) <= 255
                if m == "dense" or (continuous and base(m) != "sparse5"):
                    assert max(abs(x - target) for x in values) <= 2
                print(
                    f"   target {target}: {min(values):.2f} to {max(values):.2f}",
                    end="",
                )
        print()


def capture(key, width, stem="live-depth", method="atlas"):
    d = json.loads((DATA / f"{stem}-{key}.json").read_text())
    assert (
        d["width"] == d["sourceWidth"] == width
        and d["height"] == d["sourceHeight"] == width * 9 // 16
    )
    assert (
        d["seconds"] == 8
        and d["minRings"] < d["maxRings"]
        and d["method"] == method
        and d["count"] == 8
    )
    stamps = d["framesUs"]
    assert (
        stamps == sorted(set(stamps))
        and 0 <= stamps[0] < 200000
        and 7750000 < stamps[-1] < 8000000
    )
    used = {max(0, bisect.bisect_right(stamps, i * 1e6 / 60) - 1) for i in range(480)}
    assert d["used"] == len(used)
    print(f"{stem} {key}: {len(used)} real timestamps in 480 playback slots")


if __name__ == "__main__":
    for device in ["mac-1920", "mac-3840", "pixel", "galaxy"]:
        summarize(device)
    for device in ["pixel", "galaxy"]:
        summarize(device, "-load")
    for device in ["mac", "pixel", "galaxy"]:
        summarize(device, "-extended")
        summarize(device, "-paired")
        summarize(device, "-continuous")
        summarize(device, "-bilinear")
        summarize(device, "-material")
        summarize(device, "-families")
        summarize(device, "-overlap")
    for key, width in [("1080p", 1920), ("4k", 3840)]:
        capture(key, width)
        capture(key, width, "depth-five", "box5")
        capture(key, width, "liquid-focus", "gpuBox5")
