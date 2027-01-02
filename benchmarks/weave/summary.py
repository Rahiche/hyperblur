"""Check the archived Impeller follow-up and reproduce the comparison."""

import json
import statistics as stats
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "results/weave"


def read(name):
    return json.loads((DATA / f"combined-{name}.json").read_text())


def compare(mode):
    divisor = 12000 if mode == "fields" else 1000
    runs = [read(f"{mode}-{key}") for key in (3840, 2, 3)]
    results = []
    for data in runs:
        assert (data["width"], data["height"], data["sigma"]) == (3840, 2160, 64)
        assert data["action"] == mode and data["methods"] == runs[0]["methods"]
        trials = {}
        for method in data["methods"]:
            rows = [row for row in data["rows"] if row["method"] == method]
            assert [row["i"] for row in rows] == list(range(len(rows)))
            assert all(row["us"] > 0 for row in rows)
            trials[method] = [row["us"] / divisor for row in rows]
        assert len({len(v) for v in trials.values()}) == 1
        results.append(trials)
    count = sum(len(t["joined"]) for t in results)
    for method in runs[0]["methods"]:
        medians = [stats.median(t[method]) for t in results]
        wins = sum(
            sum(a < b for a, b in zip(t["joined"], t[method], strict=True))
            for t in results
        )
        label = f"{wins}/{count}" if method != "joined" else "—"
        print(
            f"{mode:6} {method:8} {stats.median(medians):.3f} ms   combined wins {label}"
        )


def main():
    compare("fields")
    compare("export")
    live = read("live-3840")
    for method in live["methods"]:
        rows = [r for r in live["rows"] if r["method"] == method]
        assert len(rows) == 4
        assert all(
            len(r["raster"]) == len(r["vsync"]) == len(r["ui"]) == 120 for r in rows
        )
        ms = stats.median(stats.median(r["raster"]) for r in rows) / 1000
        fps = stats.median(119e6 / (r["vsync"][-1] - r["vsync"][0]) for r in rows)
        print(f"live   {method:8} {ms:.3f} ms   {fps:.1f} fps")
    for width in (3840, 1920, 1280):
        data = read(f"quality-{width}")
        assert len(data["images"]) == 6
        psnr = min(scene["joined"][0] for scene in data["images"].values())
        peak = max(scene["joined"][1] for scene in data["images"].values())
        rows = [r for r in data["rows"] if r["method"] == "joined"]
        assert [r["shift"] for r in rows] == list(range(32))
        comb = max(r["comb"] for r in rows)
        passed = psnr >= 40 and peak <= 8 and comb <= 2
        print(
            width,
            "σ",
            data["sigma"],
            "dB",
            psnr,
            "peak",
            peak,
            "comb",
            comb,
            "pass",
            passed,
        )


if __name__ == "__main__":
    main()
