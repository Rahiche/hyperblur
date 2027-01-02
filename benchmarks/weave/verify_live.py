"""Check the archived Flutter/Metal study. Python 3.10+, no packages."""

import statistics as st
from collections import Counter, defaultdict
from pathlib import Path

from live_report import load, metal

ROOT = Path(__file__).resolve().parents[1] / "results/weave/live"
METHODS = ["stable", "minimax", "engine", "clear"]


def read(name):
    return load(ROOT / f"{name}.json.gz")


def session(name):
    data = read(name)
    assert data["paired"] and data["methods"] == METHODS
    assert data["sigma"] == 64 and data["samples"] == 96
    assert len(data["rows"]) == 3 * len(METHODS)
    assert max(data["widths"].values()) - min(data["widths"].values()) <= 6
    assert data["width"] == (1920 if name == "city1080" else 3840)
    assert data["scene"] == int(name == "tide")
    assert data["resident"] == (name == "pool")
    counts, excluded = metal(data)
    # These are the modal counts on the tested Flutter/Metal version.
    source = 0 if data["resident"] else 4
    for m, n in zip(METHODS, (6, 14, 5, 2), strict=True):
        assert Counter(counts[m]).most_common(1)[0][0] == n + source
    blocks = {}
    for m in METHODS:
        b = Counter(g for r in data["rows"] if r["method"] == m for g in r["groups"])
        assert set(b.values()) == {4}
        blocks[m] = set(b)
    assert all(groups == blocks["stable"] for groups in blocks.values())
    print(name, len(blocks["stable"]), "matched blocks. Excluded", sorted(excluded))
    return data


def compare(names):
    runs = [session(name) for name in names]
    print("Times in ms. Order", *METHODS)
    for key in ["gpu", "ready", "tail", "raster", "work"]:
        by_method = {m: [] for m in METHODS}
        wins = Counter()
        total = 0
        for run in runs:
            by_group = defaultdict(lambda: defaultdict(list))
            for m in METHODS:
                medians = []
                for row in run["rows"]:
                    if row["method"] == m:
                        medians.append(st.median(row[key]))
                        for g, t in zip(row["groups"], row[key], strict=True):
                            by_group[g][m].append(t)
                by_method[m].append(st.median(medians) / 1000)
            for timings in by_group.values():
                total += 1
                for control in ("minimax", "engine"):
                    wins[control] += st.median(timings["stable"]) < st.median(
                        timings[control]
                    )
        if key in ("gpu", "ready") and names[0] in ("city", "tide"):
            for control in ("minimax", "engine"):
                assert wins[control] > total / 2
                assert all(
                    a < b
                    for a, b in zip(
                        by_method["stable"], by_method[control], strict=True
                    )
                )
        ms = [f"{st.median(v):.3f}" for v in by_method.values()]
        print(key, *ms, *(f"{m} {n}/{total}" for m, n in wins.items()))


def quality(width):
    q = read(f"quality-{width}")
    f = read(f"fine-{width}")
    assert f["width"] == q["width"] == width and f["sigma"] == q["sigma"] == 64
    assert f["methods"] == q["methods"] and len(q["images"]) == 6
    for m in q["methods"]:
        psnr = min(img[m][0] for img in q["images"].values())
        peak = max(img[m][1] for img in q["images"].values())
        comb = max(r["comb"] for r in q["rows"] if r["method"] == m)
        tests = [r for r in f["rows"] if r["method"] == m]
        assert [(r["kind"], r["shift"]) for r in tests] == [
            (k, i) for k in range(1, 5) for i in range(32)
        ]
        step = max(max(r["maxStep"]) for r in tests)
        print(width, m, "dB", psnr, "peak", peak, "comb", comb, "motion", step)
        if m == "stable":
            assert psnr >= 40 and peak <= 8 and comb <= 2 and step <= 1


if __name__ == "__main__":
    compare(["city", "city2", "city3"])
    for scene in ("tide", "city1080", "pool"):
        compare([scene])
    for width in (3840, 1920, 1280):
        quality(width)
