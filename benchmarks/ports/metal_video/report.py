"""Check an entire Metal video session and report medians of round medians."""

from itertools import pairwise, product
import json
import math
from pathlib import Path
from statistics import median
import sys


def report(path):
    data = json.loads(Path(path).read_text())
    if "error" in data:
        raise ValueError(data["error"])
    names = data["methods"]
    cells = "pairs" in data
    expected = [
        "clear", "rgbDense", "planes", "pairedDense", "lane16", "lattice",
        "triangle", "cellRGB", "cellPlanes", "cellPaired", "cell16", "cellGrid",
        "planeDraw", "boundedDraw",
    ] if cells else [
        "clear", "rgbDense", "planes", "thinY", "thinUV", "thinBoth",
        "pairedDense", "lattice", "laneGrid", "lane16", "lane32",
    ]
    assert names == expected
    if cells:
        pairs = data["pairs"]
        assert [(f, i) for f, i, _, _ in pairs] == list(product(range(128), (6, 8, 12, 13)))
        for _, _, peak, count in pairs:
            assert 0 <= peak <= 255 and 0 <= count <= 1920*1080*4
            assert (peak == 0) == (count == 0)
    assert [f for f, _ in data["effects"]] == [0,31,32,63,64,95,96,127]
    assert all(100 < pixels < 1920*1080//3 for _, pixels in data["effects"])
    samples = data["samples"]
    assert [(r["round"], r["frame"]) for r in samples] == list(product(range(3), range(16, 128)))
    rounds = [samples[i : i+112] for i in range(0, 336, 112)]
    stamps = [[r["pts"] for r in rows] for rows in rounds]
    assert stamps[0] == stamps[1] == stamps[2]
    assert all(0.032 < b-a < 0.035 for a, b in pairwise(stamps[0]))
    for row in samples:
        assert len(row["gpuUs"]) == (len(names) if cells else len(names)*2-1)
        assert all(0 < t and math.isfinite(t) for t in row["gpuUs"])
        assert row["thermal"] in range(4)
    qa, n = data["quality"], data["channels"]
    assert n == 64 * 38 * 5 * 3
    assert [(r[0], r[1]) for r in qa] == list(product(range(128), range(1, len(names))))
    for f, m, total, peak, change, jump, screen in qa:
        assert 0 <= peak <= 255 and peak <= total <= n * peak
        assert 0 <= jump <= 510 and jump <= change <= n * jump
        assert (0 <= screen <= 255) if f % 32 in (0, 31) else screen == -1
        if m == 1:
            assert total == change == 0 and screen <= 0
        if f == 0:
            assert change == 0
    if cells:
        # Filtered levels must agree when only the draw pipeline changes.
        by_key = {(r[0], r[1]): r[2:6] for r in qa}
        for base, draw in [(2, 6), (1, 7), (2, 8), (3, 9), (4, 10), (5, 11), (2, 12), (2, 13)]:
            assert all(by_key[f, base] == by_key[f, draw] for f in range(128))
    print(data["gpu"], data["os"], "thermal states", sorted(set(r["thermal"] for r in samples)))
    print("GPU microseconds | scene per round | scene | " + ("" if cells else "prep | ") +
          "atlas MAE, peak, temporal peak, screen peak")
    def times(j):
        return [median(r["gpuUs"][j] for r in rows) for rows in rounds]

    chart = {}
    for i, name in enumerate(names):
        full = times(i)
        prep = times(i + len(names) - 1) if i and not cells else []
        quality = []
        print(f"{name:12}", *(f"{t:7.2f}" for t in full), f"| {median(full):7.2f}", end="")
        if i:
            q = [r for r in qa if r[1] == i]
            quality = [
                round(sum(r[2] for r in q) / (n*128), 4),
                *(max(r[k] for r in q) for k in (3, 5, 6)),
            ]
            if prep:
                print(f" | {median(prep):7.2f}", end="")
            print(f" | {quality[0]:.4f}", *quality[1:])
        else:
            print()
        # Match the Android chart's units while retaining the Metal timing boundary.
        chart[name] = [
            [[round(t / 1000, 6) for t in run] for run in (prep, full)], quality
        ]
    differences = {}
    if cells:
        for i in (6, 8, 12, 13):
            match = [r for r in pairs if r[1] == i]
            differences[names[i]] = [max(r[2] for r in match), sum(r[3] for r in match)]
        print("RGBA peak and channel count differing from planes across all 128 frames", differences)
        candidate = times(names.index("boundedDraw"))
        for base in ("planes", "planeDraw", "cellPlanes"):
            ref = times(names.index(base))
            wins = sum(a < b for a, b in zip(candidate, ref))
            saving = 100 * (1 - median(candidate) / median(ref))
            print(f"boundedDraw vs {base} {saving:.2f}% saved, {wins}/3 round medians lower")
    return dict(
        **({"differences": differences} if cells else {}),
        chart=chart, width=1920, height=1080, gpu=data["gpu"], os=data["os"],
        thermal=sorted(set(r["thermal"] for r in samples)),
    )


if __name__ == "__main__":
    for path in sys.argv[1:]:
        report(path)
