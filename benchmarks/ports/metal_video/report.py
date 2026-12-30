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
    assert names == [
        "clear", "rgbDense", "planes", "thinY", "thinUV", "thinBoth",
        "pairedDense", "lattice", "laneGrid", "lane16", "lane32",
    ]
    assert [f for f, _ in data["effects"]] == [0,31,32,63,64,95,96,127]
    assert all(100 < pixels < 1920*1080//3 for _, pixels in data["effects"])
    samples = data["samples"]
    assert [(r["round"], r["frame"]) for r in samples] == list(product(range(3), range(16, 128)))
    rounds = [samples[i : i+112] for i in range(0, 336, 112)]
    stamps = [[r["pts"] for r in rows] for rows in rounds]
    assert stamps[0] == stamps[1] == stamps[2]
    assert all(0.032 < b-a < 0.035 for a, b in pairwise(stamps[0]))
    for row in samples:
        assert len(row["gpuUs"]) == len(names)*2-1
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
    print(data["gpu"], data["os"], "thermal states", sorted(set(r["thermal"] for r in samples)))
    print("GPU microseconds | scene per round | scene | prep | atlas MAE, peak, temporal peak, screen peak")
    for i, name in enumerate(names):
        def times(j):
            return [median(r["gpuUs"][j] for r in rows) for rows in rounds]
        full = times(i)
        print(f"{name:12}", *(f"{t:7.2f}" for t in full), f"| {median(full):7.2f}", end="")
        if i:
            prep = median(times(i+len(names)-1))
            q = [r for r in qa if r[1] == i]
            print(f" | {prep:7.2f} | {sum(r[2] for r in q) / (n*128):.4f}",
                  *(max(r[k] for r in q) for k in (3, 5, 6)))
        else:
            print()


if __name__ == "__main__":
    for path in sys.argv[1:]:
        report(path)
