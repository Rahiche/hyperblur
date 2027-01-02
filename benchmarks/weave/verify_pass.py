"""Reproduce the measured Impeller pass comparisons using Python 3.10+."""

from pathlib import Path
from statistics import median

from live_report import load
from pass_report import METHODS, report

ROOT = Path(__file__).resolve().parents[1] / "results/weave/impeller"
ALL = [*METHODS, "enginePaint"]


def path(name):
    return ROOT / f"{name}.json.gz"


def check(name):
    data = load(path(name))
    assert data["methods"] == ALL and data["sigma"] == 64
    assert data["width"] == (1920 if name == "hd" else 3840)
    assert data["scene"] == int(name == "tide")
    assert data["widths"] == {m: 158 if m == "minimax" else 162 for m in ALL}
    p = data["pass"]
    assert p["device"] == "Apple M3" and p["groups"] == 4
    assert p["direct"] == (name != "image") and p["count"] > 0
    assert p["mips"] == (0 if p["direct"] else p["count"])
    if data["action"] == "live":
        assert len(data["rows"]) == 3 * len(ALL) and data["samples"] == 80
        assert data["paired"] == (name != "fps")
        assert ("metal" in data) == data["paired"]
    return data


def quality():
    q, f = check("quality"), check("fine")
    assert len(q["images"]) == 6
    assert q["pass"]["count"] == 39 and f["pass"]["count"] == 129
    for m in ALL:
        psnr = min(entry[m][0] for entry in q["images"].values())
        peak = max(entry[m][1] for entry in q["images"].values())
        tests = [r for r in f["rows"] if r["method"] == m]
        assert [(r["kind"], r["shift"]) for r in tests] == [
            (k, i) for k in range(1, 5) for i in range(32)
        ]
        comb = max(x["comb"] for x in q["rows"] if x["method"] == m)
        steps = [
            max(max(r["maxStep"]) for r in tests if r["kind"] == k) for k in range(1, 5)
        ]
        print(m, "min dB", psnr, "peak", peak, "comb", comb, "steps", steps)
        if m in ("chip", "stable"):
            assert psnr >= 40 and peak <= 8 and comb <= 2 and max(steps) <= 1


if __name__ == "__main__":
    city = [f"city-{s}" for s in (812, 204, 548)]
    assert len({check(name)["seed"] for name in city}) == len(city)
    report([path(name) for name in city])
    for name in ("tide", "hd", "image"):
        check(name)
        report([path(name)])
    plain = check("fps")
    for m in ALL:
        times = [r["vsync"] for r in plain["rows"] if r["method"] == m]
        print(
            m,
            "fps",
            round(median((len(t) - 1) * 1e6 / (t[-1] - t[0]) for t in times), 1),
        )
    quality()
