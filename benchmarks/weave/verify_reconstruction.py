"""Validate the packed-layer trials using only Python 3.10+."""

from pathlib import Path
from statistics import median

from live_report import load
from pass_report import report

ROOT = Path(__file__).resolve().parents[1] / "results/weave/reconstruction"
SEEDS = (812, 204, 548)


def path(name):
    return ROOT / f"{name}.json.gz"


def checked(name, width=3840):
    data = load(path(name))
    p = data["pass"]
    assert p["device"] == "Apple M3" and p["direct"] and p["groups"] == 4
    assert p["mips"] == 0 and p["count"] > 0
    assert data["sigma"] == 64 and data["width"] == width
    assert data["height"] == width * 9 // 16
    assert p.get("intervals", 255) == (
        254 if name.startswith("mid-") else 256 if name.startswith("binary-") else 255
    )
    if "enginePaint" in data["methods"]:
        assert data["settings"]["enginePaint"] == 110.85525299695136
    for m in data["methods"]:
        assert data["widths"][m] == {
            "tent": 166,
            "tent8": 166,
            "write": 164,
            "minimax": 158,
        }.get(m, 162)
    return data


def timed(prefix, methods, mirror=False):
    paths = []
    for seed in SEEDS:
        name = f"{prefix}-{seed}"
        d = checked(name)
        assert d["seed"] == seed and d["scene"] == 0
        assert d["methods"] == methods
        assert d["action"] == "live" and d["samples"] == 80
        assert d["pass"]["mirror"] == mirror
        assert len(d["rows"]) == 3 * len(methods)
        paths.append(path(name))
    report(paths)


def quality(name, window=False):
    d = checked(name)
    images = d["images"]
    assert set(images) == {
        "edge",
        "orbit",
        "tide",
        "drift",
        "alpine_golden",
        "tokyo_neon",
    }
    assert d["action"] == "quality"
    p = d["pass"]
    methods = d["methods"]
    scaled = len(set(methods) & {"layer", "tent", "tent8"})
    assert p["composed"] == (3 if window else 39) * scaled
    if window:
        assert p["captured"] == 4 + 36 * len(methods)
        assert p["scaled"] == 36 * scaled
        assert "3840x2160-552" in p["variants"]
    for m in methods:
        values = [v[m] for v in images.values()]
        worst = min(v[0] for v in values)
        peak = max(v[1] for v in values)
        comb = max(row["comb"] for row in d["rows"] if row["method"] == m)
        print(name, m, "min dB", worst, "peak", peak, "comb", comb)
        if m != "enginePaint":
            assert worst >= 52 and peak <= 4 and comb <= 1


def motion(name, window=False, quarters=False):
    d = checked(name, 1920 if quarters else 3840)
    assert d["action"] == "fine"
    sub = 4 if quarters else 1
    assert d.get("substeps", 1) == sub
    count = 5 if quarters else 4
    p = d["pass"]
    scaled = len(set(d["methods"]) & {"layer", "tent", "tent8"})
    if window:
        assert p["captured"] == count * 32 * sub * len(d["methods"])
        assert p["scaled"] == count * 32 * sub * scaled
    else:
        assert p["composed"] == (count * 32 * sub + 1) * scaled
    for m in d["methods"]:
        rows = [r for r in d["rows"] if r["method"] == m]
        assert [(r["kind"], r["shift"]) for r in rows] == [
            (k, i / sub) for k in range(1, count + 1) for i in range(sub * 32)
        ]
        assert all(r["n"] == (90736 if not quarters else 14536) for r in rows)

        def maxima(key, rows=rows):
            return [
                max(max(r[key]) for r in rows if r["kind"] == k)
                for k in range(1, count + 1)
            ]

        steps = maxima("maxStep")
        fixed = maxima("fixedStep") if "fixedStep" in rows[0] else None
        print(name, m, "tracked", steps, "stationary", fixed)
        if window and m == "tent8":
            assert max(fixed) <= int(quarters)
            assert max(steps) <= 3
            if not quarters:
                assert not any(sum(r["fixedSse"]) for r in rows)
        if not window:
            assert max(steps) <= 1
            if m.startswith("tent") and not quarters:
                assert max(steps) == 0 and not any(sum(r["sse"]) for r in rows)


def fps(name):
    d = checked(name)
    assert not d["paired"] and "metal" not in d and d["pass"]["scaled"] > 0
    for m in d["methods"]:
        t = [r["vsync"] for r in d["rows"] if r["method"] == m]
        assert len(t) == 3
        print(
            name,
            m,
            "fps",
            round(median((len(v) - 1) * 1e6 / (v[-1] - v[0]) for v in t), 1),
        )


if __name__ == "__main__":
    report([path("erase-pilot")])
    timed("tent-city", ["tent", "layer", "chip", "enginePaint"])
    timed("tent-composite", ["tent", "enginePaint"], mirror=True)
    quality("erase-q")
    motion("erase-f")
    quality("tent-q")
    motion("tent-f")
    quality("tent-window-q", window=True)
    timed("final-normal", ["tent8", "enginePaint"])
    timed("final-extra", ["tent8", "enginePaint"], mirror=True)
    quality("final-q")
    quality("final-window-q", window=True)
    motion("final-f")
    motion("tent-screen", window=True)
    motion("tent-quarters", window=True, quarters=True)
    for name, scene, width in (
        ("final-tide", 1, 3840),
        ("final-drift", 2, 3840),
        ("final-hd", 0, 1920),
    ):
        data = checked(name, width)
        assert data["scene"] == scene
        report([path(name)])
    fps("final-fps")
    motion("final-quarters", quarters=True)
    quality("mid-window-q", window=True)
    motion("mid-screen", window=True)
    for name in ("mid-quarters", "binary-quarters"):
        motion(name, window=True, quarters=True)
    controls = checked("controls")
    assert controls["methods"] == [
        "tent8",
        "stable",
        "minimax",
        "engine",
        "enginePaint",
    ]
    report([path("controls")])
    quality("check-window", window=True)
    assert checked("check-window")["images"] == checked("final-window-q")["images"]
