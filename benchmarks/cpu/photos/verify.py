"""Recompute the historical headline comparisons from per-image CSV rows."""

import argparse
import csv
import gzip
import json
import random
from collections import defaultdict
from math import isfinite
from pathlib import Path
from statistics import mean, median

DATA = Path(__file__).resolve().parents[2] / "results" / "cpu-photos"


def rows(name):
    path = DATA / name
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rt", newline="") as f:
        yield from csv.DictReader(f)


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def close(x, y):
    check(abs(float(x) - float(y)) < 0.000011, f"{x} differs from {y}")


def read_stage(stage):
    spec = json.loads((DATA / (stage + ".json")).read_text())
    expected = {
        (mode, int(s), name)
        for mode, levels in spec["spec"].items()
        for s, names in levels.items()
        for name in names
    }
    if stage == "test":
        check(
            spec["spec"] == json.loads((DATA / "selection.json").read_text()), "Test grid differs"
        )
    indices = {
        "test": range(30, 330),
        "cal": range(30),
        "solo": range(30, 330, 20),
        "balanced": range(30, 330, 5),
    }
    check(spec["indices"] == list(indices[stage]), "Incorrect calibration or evaluation split")
    groups = defaultdict(list)
    for r in rows(stage + ".csv.gz"):
        trials = [float(r["t" + str(k)]) for k in range(spec["reps"])]
        check(all(isfinite(t) and t > 0 for t in trials), "Invalid timing")
        check(abs(median(trials) - float(r["ms"])) < 0.00011, "Incorrect trial median")
        key = r["mode"], int(r["sigma"]), r["name"]
        groups[key].append(r)
    check(groups.keys() == expected, "Missing or unexpected methods")
    for key, batch in groups.items():
        check([int(r["i"]) for r in batch] == spec["indices"], f"Incorrect pairing for {key}")
    if stage != "cal":
        summary = list(rows(stage + "_summary.csv"))
        check(len(summary) == len(groups), "Missing summary")
        for entry in summary:
            batch = groups[entry["mode"], int(entry["target"]), entry["method"]]
            for k in ["ms", "psnr", "p99", "edge_rmse"]:
                close(median(float(r[k]) for r in batch), entry[k])
    print(stage, len(groups) * len(spec["indices"]), "complete records")
    return groups


def widths():
    estimates = defaultdict(list)
    for r in rows("edges.csv.gz"):
        s = int(r["sigma"])
        estimates[r["mode"], s, r["name"]].extend(abs(float(r[k]) / s - 1) for k in ("x", "y"))
    check(all(len(v) == 16 for v in estimates.values()), "Missing width probes")
    return {key: max(v) <= 0.05 and mean(v) <= 0.03 for key, v in estimates.items()}


def compare(a, b, width_ok):
    ratio = [float(y["ms"]) / float(x["ms"]) for x, y in zip(a, b)]

    def gaps(field):
        return [float(x[field]) - float(y[field]) for x, y in zip(a, b)]

    db = gaps("psnr")
    absolute = sorted(map(abs, db))
    rank = 0.9 * (len(db) - 1)
    index = int(rank)
    p90 = absolute[index] + (rank - index) * (absolute[index + 1] - absolute[index])
    tail = median(map(abs, gaps("p99")))
    edge = median(map(abs, gaps("edge_rmse")))
    match = width_ok and abs(median(db)) <= 0.5 and p90 <= 1.5 and tail <= 0.25 and edge <= 0.25
    metrics = {
        "speed": median(ratio),
        "db": median(db),
        "abs_db90": p90,
        "p99_gap": tail,
        "edge_gap": edge,
        "faster": sum(r > 1 for r in ratio),
        "n_within_05": sum(x <= 0.5 for x in absolute),
    }
    return match, metrics, ratio


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--bootstrap",
        action="store_true",
        help="Also check the archived 95%% intervals using NumPy",
    )
    args = parser.parse_args()
    manifest = list(rows("manifest.csv"))
    check(
        [int(r["DIV2K"]) for r in manifest] == random.Random(431706).sample(range(1, 801), 330),
        "Wrong corpus",
    )
    for k in ["source_sha256", "jpeg_sha256"]:
        check(len({r[k] for r in manifest}) == 330, "Duplicate source")
    for i, row in enumerate(manifest):
        check(int(row["index"]) == i and (row["split"] == "cal") == (i < 30), "Bad split")
    blender = json.loads((DATA / "validated.json").read_text())
    check(len(blender) == 10 and max(r["max"] for r in blender) < 4.18e-7, "Blender validation")
    check(
        max(float(r["max_error"]) for r in rows("referencecheck.csv")) < 1e-8,
        "Reference validation",
    )
    cal = read_stage("cal")
    test = read_stage("test")
    read_stage("solo")
    read_stage("balanced")
    valid = widths()
    keys = set()
    for row in rows("headline.csv"):
        mode, s = row["mode"], int(row["target"])
        a = (mode, s, row["hb"])
        b = (mode, s, row["other"])
        keys.add((mode, s, b[-1][0]))
        if b[-1].startswith("q"):
            candidates = []
            for k, batch in cal.items():
                if k[:2] != (mode, s) or k[-1][0] in "hfb":
                    continue
                if mode == "jpeg" and k[-1][1] != "1":
                    continue
                if compare(cal[a], batch, valid[a] and valid[k])[0]:
                    candidates.append((median(float(r["ms"]) for r in batch), k))
            check(min(candidates)[1] == b, "OpenCV choice differs from calibration")
        for split in [cal, test]:
            passed, stats, ratios = compare(split[a], split[b], valid[a] and valid[b])
            check(passed and row["both"] == "1", f"Quality mismatch at {a} vs {b}")
        for k, v in stats.items():
            close(v, row[k])
        for group, prefix in [(test[a], "hb_"), (test[b], "other_")]:
            for field in ("ms", "psnr"):
                close(median(float(r[field]) for r in group), row[prefix + field])
        if args.bootstrap:
            import numpy as np

            draws = np.random.default_rng(651079).choice(ratios, (4000, len(ratios)), replace=True)
            lo, hi = np.quantile(np.median(draws, axis=1), [0.025, 0.975])
            close(lo, row["ci_low"])
            close(hi, row["ci_high"])
        print(f"{mode:4} sigma {s:2}   {a[-1]:5} vs {b[-1]:5}   {stats['speed']:.3f}x")
    check(
        keys
        == {(m, s, k) for m in ["u8", "jpeg"] for s in [16, 32, 48, 64, 96] for k in ["b", "q"]},
        "Incomplete headlines",
    )


if __name__ == "__main__":
    main()
