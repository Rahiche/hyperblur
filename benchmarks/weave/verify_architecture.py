"""Validate the archived M3 experiments and reproduce the tables, Python 3.10+."""

from collections import defaultdict
from pathlib import Path
from statistics import median

from architecture_report import timing, trials
from live_report import load, metal

ROOT = Path(__file__).resolve().parents[1] / "results/weave/architecture"
SEEDS = (812, 204, 548)


def read(name):
    data = load(ROOT / f"{name}.json.gz")
    assert data["sigma"] == 64
    if "hardware" in data:
        h = data["hardware"]
        assert h["device"] == "Apple M3" and h["apple9"]
        assert h["tileSize"] == h["simd"] == 32
    return data


def native():
    for mode in ("tiles", "present"):
        runs = [read(f"{mode}-{s}") for s in SEEDS]
        for seed, d in zip(SEEDS, runs, strict=True):
            assert d["seed"] == seed and d["width"] == 3840 and d["action"] == mode
            if mode == "present":
                assert d["samples"] == 64 and d["hardware"]["frames"] == [912, 912]
                assert len(list(trials(d, "gpu"))) == 3
            else:
                assert d["samples"] == 48 and len(d["rows"]) == 6
                assert all(r["batch"] == 4 and r["warmup"] == 8 for r in d["rows"])
                assert all(len(list(trials(d, full))) == 3 for full in (False, True))
        timing(runs)
    d = read("tiles-1920")
    assert d["width"] == 1920
    timing([d])
    for width in (1280, 3840):
        q = read(f"quality-{width}")
        motion = read(f"motion-{width}")
        assert q["width"] == motion["width"] == width
        assert q["hardware"]["methods"] == motion["hardware"]["methods"]
        assert len(q["images"]) == len(q["meanErrors"]) == 6
        assert [r["kind"] for r in motion["rows"]] == [1, 2, 3, 4]
        for m in q["hardware"]["methods"]:
            assert q["edgeWidths"][m] == 162
            psnr = min(s[m][0] for s in q["images"].values())
            peak = max(s[m][1] for s in q["images"].values())
            err = max(s[m] for s in q["meanErrors"].values())
            steps = []
            for r in motion["rows"]:
                (t,) = [v for v in r["motion"] if v["method"] == m]
                assert len(t["steps"]) == 32 and t["n"] > 0
                steps.append(max(max(x) for x in t["steps"]))
            print(
                width,
                m,
                "dB",
                psnr,
                "peak",
                peak,
                "tile error",
                round(err, 4),
                "steps",
                steps,
            )
            assert psnr >= 40 and peak <= 8 and max(steps) <= 1
            assert err <= (2 if m == "pyramid" else 0.2)


def flutter_runs(names):
    runs = [read(name) for name in names]
    methods = runs[0]["methods"]
    for d in runs:
        assert d["paired"] and d["methods"] == methods and not d["resident"]
        assert d["width"] == 3840 and d["samples"] == 80 and d["scene"] == 0
        counts, rejected = metal(d)
        assert not rejected and all(sum(c.values()) == 240 for c in counts.values())
        assert max(d["widths"].values()) - min(d["widths"].values()) <= 6
    print("Flutter ms", *methods)
    for metric in ("gpu", "ready", "tail", "raster"):
        sessions = []
        blocks = []
        for d in runs:
            groups = defaultdict(lambda: defaultdict(list))
            times = defaultdict(list)
            for r in d["rows"]:
                m = r["method"]
                times[m].append(median(r[metric]))
                for g, t in zip(r["groups"], r[metric], strict=True):
                    groups[g][m].append(t)
            sessions.append({m: median(times[m]) for m in methods})
            assert len(groups) == 60
            for poses in groups.values():
                assert all(len(poses[m]) == 4 for m in methods)
                blocks.append({m: median(poses[m]) for m in methods})
        print(
            metric, *(f"{median(s[m] for s in sessions) / 1000:.3f}" for m in methods)
        )
        for m in ("pair", "stable"):
            wins = {o: sum(b[m] < b[o] for b in blocks) for o in methods if o != m}
            print(m, "block wins out of", len(blocks), wins)


def flutter_quality():
    q, f = read("flutter-quality"), read("flutter-fine")
    assert len(q["quadMaxDelta"]) == 6 and max(q["quadMaxDelta"].values()) == 0
    assert q["width"] == 3840 and f["width"] == 1280
    for m in q["methods"]:
        assert q["widths"][m] == 162
        assert min(s[m][0] for s in q["images"].values()) >= 40
        assert max(s[m][1] for s in q["images"].values()) <= 8
        assert max(r["comb"] for r in q["rows"] if r["method"] == m) <= 2
        rows = [r for r in f["rows"] if r["method"] == m]
        assert [(r["kind"], r["shift"]) for r in rows] == [
            (k, i) for k in range(1, 5) for i in range(32)
        ]
        assert max(max(r["maxStep"]) for r in rows) <= 1


if __name__ == "__main__":
    native()
    flutter_quality()
    flutter_runs(["flutter-live"])
    flutter_runs([f"live-{seed}" for seed in SEEDS])
