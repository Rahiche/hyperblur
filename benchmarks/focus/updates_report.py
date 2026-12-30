"""Validate the live damage experiments and summarize each session separately."""

import json
from collections import Counter, defaultdict
from itertools import pairwise, product
from statistics import median

from report import DATA, SIZES, metrics

N = 132


def check(device, suite):
    data = json.loads((DATA / f"{device}-{suite}.json").read_text())
    width, height, hz = SIZES[device]
    assert (data["width"], data["height"]) == (width, height)
    assert data["samples"] == N and abs(data["refresh"] - hz) < 0.1
    density = suite == "density"
    methods = (
        "box5,mass5,minimax5,engine5,engineGate5,clear"
        if density
        else "box5,cache5,gate5,adaptive5,engine5,engineGate5,clear"
    ).split(",")
    scenes = [4, 5] if density else [1, 2, 3]
    assert set(data["calibration"]) == set(methods)
    assert set(data["pose"]) == set(methods) - {"clear"}
    for m, pose in data["pose"].items():
        assert pose["changed"] > 0 and pose["intersection"] / pose["union"] > 0.96
        if m not in ("minimax5", "engine5", "engineGate5"):
            assert pose["rgbError"] == 0
        record = data["calibration"][m][-1]
        assert len(record["profiles"]) == len(record["widths"]) == 8
        for i, (w, p) in enumerate(zip(record["widths"], record["profiles"])):
            assert (
                abs(w / ((48 + 8 * i) * 2.5631) - 1) < 0.10
                and len(p) == 151
                and p[0] < 25
                and p[-1] >= 230
            )
    assert (
        data["calibration"]["engine5"][-1]["settings"]
        == data["calibration"]["engineGate5"][-1]["settings"]
    )
    expected = Counter({k: 3 for k in product(scenes, methods)})
    groups = defaultdict(list)
    prev = -1
    for row in data["runs"]:
        m, scene = row["method"], row["lights"]
        assert (
            row["continuous"]
            and row["count"] == 8
            and row["minRings"] < row["maxRings"]
        )
        assert row["width"] == width and row["height"] == height
        assert row["linear"] == (m != "clear")
        if m == "minimax5":
            assert row["pattern"] == "minimax"
        if m != "clear":
            bank = row["bank"]
            assert (
                len(bank) == 5
                and bank[0] == 48
                and bank[-1] == 104
                and all(a < b for a, b in pairwise(bank))
            )
        for k in ["frames", "vsync", "ui", "raster", "total"]:
            values = row[k]
            assert len(values) == N and min(values) > 0
            if k in ("frames", "vsync"):
                assert all(a < b for a, b in pairwise(values))
        assert prev < row["first"] <= row["frames"][0] - 24
        prev = row["frames"][-1]
        if m == "clear":
            work = {"off": N}
        elif m == "cache5" and scene != 3:
            work = {"patch": N}
        elif m in ("gate5", "adaptive5", "engineGate5", "mass5") and scene in (1, 4):
            work = {"reuse": N}
        elif m in ("gate5", "adaptive5", "engineGate5") and scene == 2:
            work = {
                "reuse": N * 3 // 4,
                ("patch" if m == "adaptive5" else "full"): N // 4,
            }
        else:
            work = {"full": N}
        assert Counter(row["actions"]) == work, (
            device,
            scene,
            m,
            Counter(row["actions"]),
        )
        groups[scene, m].append(metrics(row, hz))
    assert {k: len(v) for k, v in groups.items()} == expected
    peak = defaultdict(int)
    assert len(data["edits"]) == 30
    for i, row in enumerate(data["edits"]):
        assert set(row) == (
            {"mass5", "minimax5"} if density else {"cache5", "adaptive5", "gate5"}
        )
        for m, info in row.items():
            action, bound, error, total, size = info[:5]
            assert size == ((width + 31) // 32 + 4) * ((height + 31) // 32 + 4) * 5 * 4
            assert 0 <= bound <= 2 and 0 <= error <= total <= error * size
            if density:
                assert info[5] == len(range(44, width - 8, 128)) * len(
                    range(40, height - 16, 128)
                )
                if m == "mass5":
                    reuse = 0 < i < 16
                    assert action == ("reuse" if reuse else "full")
                    assert bound == (255 / 128 if reuse else 0)
                    assert error <= 2 and (reuse or error == 0)
            elif m == "cache5":
                assert action == ("full" if i == 0 else "patch") and bound == 0
            elif i in (0, 12, 16, 20, 24, 28, 29):
                assert action == ("full" if m == "gate5" or i == 0 else "patch")
                assert bound == 0
            else:
                assert action == "reuse" and 0 < bound <= 2
            peak[m] = max(peak[m], error)
    print(device, suite, "peak differences", dict(peak))
    print("scene method fps ui raster p95raster p95span long gaps percent")
    for k, v in sorted(groups.items()):
        print(*k, *(f"{median(x):.2f}" for x in zip(*v)))
    return len(data["runs"]) * N


if __name__ == "__main__":
    count = sum(
        check(d, s)
        for d, s in product(["mac", "pixel", "galaxy"], ["updates", "density"])
    )
    assert count == 39204
    print(count, "live frame samples with work labels")
