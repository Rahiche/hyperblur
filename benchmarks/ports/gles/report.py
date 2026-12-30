"""Native ES 3 synchronized wall time. Keep preparation and full passes separate."""

from pathlib import Path
import json
from itertools import pairwise
from statistics import median

root = Path(__file__).resolve().parents[2] / "results/focus"
methods = ("dense", "sparse", "copy", "center", "quad", "direct", "project", "clear")


def check(name, w, h):
    data = json.loads((root / f"{name}-gles.json").read_text())
    assert (data["width"], data["height"]) == (w, h)
    runs = data["runs"]
    quality = data["quality"]
    assert len(quality) == 12 and len(runs) == 75
    arms = {
        (key, show)
        for key in methods
        for show in (True, False)
        if show or key != "clear"
    }
    for k in range(0, 75, 15):
        assert {(r["method"], r["display"]) for r in runs[k : k + 15]} == arms
    for run in runs:
        assert len(run["startsUs"]) == len(run["elapsedUs"]) == 84
        assert all(a < b for a, b in pairwise(run["startsUs"]))
        assert min(run["elapsedUs"]) > 0
    n = 15 * ((w + 31) // 32 + 4) * ((h + 31) // 32 + 4)
    for i, r in enumerate(quality):
        for k in methods:
            if k != "clear":
                peak, total, count = r[k]
                assert count == n and peak <= total <= count * peak
            if i in (0, 5):
                peak, total, count = r["screen_" + k]
                assert count == 3 * w * h and peak <= total <= count * peak
                if k == "clear":
                    assert peak > 30 and total > count * 0.1
                else:
                    assert peak < 30
        assert r["dense"][0] == 0
    print(
        name,
        data["renderer"],
        data["version"],
        "setup ms",
        data["setupUs"] / 1000,
        "two means",
        data["meansUs"] / 1000,
    )
    print(
        "thermal",
        sorted({r["thermal"] for r in runs}),
        "rates",
        sorted({r["rate"] for r in runs}),
    )
    print("method, preparation ms, full ms, atlas peak, on-screen peak at two poses")
    for key in methods:
        times = []
        for show in (False, True):
            medians = [
                median(r["elapsedUs"]) / 1000
                for r in runs
                if r["display"] == show and r["method"] == key
            ]
            times.append(f"{median(medians):.3f}" if medians else "—")
        print(
            key,
            *times,
            max((r[key][0] for r in quality if key in r), default="—"),
            *(quality[i]["screen_" + key][0] for i in [0, 5]),
        )


if __name__ == "__main__":
    check("pixel", 2142, 960)
    check("galaxy", 2343, 1080)
    check("a05s", 2400, 1080)
