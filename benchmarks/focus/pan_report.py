"""Verify the Flutter history runs and summarize sessions without pooling phones."""

from collections import Counter, defaultdict
from itertools import pairwise, product
from statistics import median
import json
import math
import sys

from report import DATA, SIZES, metrics

N = 132
pan = ("box5", "pan5", "minimax5", "engine5", "enginePan5", "clear")
smooth = ("box5", "pan5", "linear5", "mid5", "engine5", "clear")


def session(device, name):
    data = json.loads((DATA / f"{device}-{name}.json").read_text())
    w, h, hz = SIZES[device]
    assert (data["width"], data["height"]) == (w, h)
    assert data["samples"] == N and abs(data["refresh"] - hz) < 0.1
    methods, scenes = (pan, [6, 7, 8]) if name == "pan" else (smooth, [7, 9])
    assert set(data["calibration"]) == set(methods)
    assert set(data["pose"]) == set(methods) - {"clear"}
    for method, pose in data["pose"].items():
        assert pose["changed"] > 0 and pose["intersection"] / pose["union"] > 0.96
        if method in ("pan5", "mid5", "linear5", "box5"):
            assert pose["rgbError"] == 0
        calibration = data["calibration"][method][-1]
        assert len(calibration["profiles"]) == len(calibration["widths"]) == 8
        for i, (width, profile) in enumerate(
            zip(calibration["widths"], calibration["profiles"])
        ):
            assert abs(width / ((48 + 8 * i) * 2.5631) - 1) < 0.10
            assert len(profile) == 151 and profile[0] < 25 and profile[-1] >= 230
    if name == "pan":
        assert (
            data["calibration"]["engine5"][-1]["settings"]
            == data["calibration"]["enginePan5"][-1]["settings"]
        )
    expected = Counter({k: 3 for k in product(scenes, methods)})
    groups = defaultdict(list)
    last = -1
    for row in data["runs"]:
        scene, method = row["lights"], row["method"]
        assert (
            row["count"] == 8
            and row["continuous"]
            and row["minRings"] < row["maxRings"]
        )
        assert (row["width"], row["height"]) == (w, h)
        assert row["linear"] == (method != "clear")
        if method != "clear":
            bank = row["bank"]
            assert (
                len(bank) == 5
                and bank[0] == 48
                and bank[-1] == 104
                and all(a < b for a, b in pairwise(bank))
            )
        if method == "minimax5":
            assert row["pattern"] == "minimax"
        for k in ("frames", "vsync", "ui", "raster", "total", "actions"):
            assert len(row[k]) == N
            if k != "actions":
                assert min(row[k]) > 0
            if k in ("frames", "vsync"):
                assert all(a < b for a, b in pairwise(row[k]))
        assert last < row["first"] <= row["frames"][0] - 24
        last = row["frames"][-1]
        actions = Counter(row["actions"])
        if method == "clear":
            assert actions == {"off": N}
        elif method in ("pan5", "enginePan5", "mid5", "linear5") and scene != 8:
            if scene == 6:
                assert actions == {"aligned": N}
            else:
                assert (
                    set(actions) == {"aligned", "bounded"} and actions["bounded"] > 100
                )
        else:
            assert actions == {"full": N}
        expected[scene, method] -= 1
        groups[scene, method].append(metrics(row, hz))
    assert all(n == 0 for n in expected.values())
    output = {}
    print(device, name, len(data["runs"]) * N, "frames")
    for scene, method in product(scenes, methods):
        values = [round(median(col), 4) for col in zip(*groups[scene, method])]
        print(scene, method, *values[:4])
        output.setdefault(scene, {})[method] = values
    areas = ((w + 31) // 32 + 4) * ((h + 31) // 32 + 4) * 5 * 4
    tests = scenes if name == "pan" else [7, 9, 10, 11]
    assert [(r["scene"], r["index"]) for r in data["edits"]] == list(
        product(tests, range(16))
    )
    quality = {}
    for scene in tests:
        rows = [r for r in data["edits"] if r["scene"] == scene]
        for m in (
            ("pan5", "minimax5")
            if name == "pan"
            else ("pan5", "mid5", "linear5", "minimax5")
        ):
            peak = jump = total = squares = 0
            for i, r in enumerate(rows):
                px, sm, n, *extra = r[m]
                assert n == areas and 0 <= px <= sm <= px * n
                peak = max(peak, px)
                total += sm
                bound, area = r["bound"], r["area"]
                if extra:
                    j, sq, bound, area = extra
                    assert 0 <= j * j <= sq <= j * j * n
                    if i == 0:
                        assert sq == 0
                    jump = max(jump, j)
                    squares += sq
                if m != "minimax5":
                    t = (3 if scene == 9 else 1) * min(i, 16 - i)
                    d = 0 if scene in (6, 8) else min(t % 8, (-t) % 8)
                    error = d * 255 * 4108226 / (32 * (1 << 24))
                    if m == "linear5":
                        error *= 2 * (1 - d / 8)
                    assert abs(bound - error) < 1e-6 and px <= math.ceil(bound) + 2
                    assert (area > 0) == (i != 0 and scene != 8) and area <= w * h
            q = [peak, round(total / (16 * areas), 4)]
            if name != "pan":
                q += [jump, round(math.sqrt(squares / (15 * areas)), 4)]
            print("probe", scene, m, *q)
            quality.setdefault(scene, {})[m] = q
    return dict(timing=output, probes=quality)


if __name__ == "__main__":
    summary = {
        key: {suite: session(key, suite) for suite in ["pan", "smooth", "early"]}
        for key in ("mac", "pixel", "galaxy")
    }
    summary["mac"]["repeat"] = session("mac", "repeat")
    path = DATA.parents[2] / "docs/pan-data.js"
    payload = (
        "// Generated by benchmarks/focus/pan_report.py\nwindow.blurPan = "
        + json.dumps(summary, separators=(",", ":"))
        + ";\n"
    )
    if "--write" in sys.argv:
        path.write_text(payload)
    else:
        assert path.read_text() == payload
