"""Validate and summarize the public-ABI rerun, independently of the old measurements."""

import argparse
import csv
import gzip
import hashlib
import json
import math
from collections import defaultdict
from pathlib import Path
from statistics import mean, median

from verify import check, compare

ROOT = Path(__file__).resolve().parents[3]
DATA = ROOT / "benchmarks/results/cpu-native"
SIGMAS = (16, 32, 48, 64, 96)
MATCH = {"u8": ("q4", "q8", "q16", "q16", "q16"), "jpeg": ("q8", "q8", "q16", "q16", "q16")}
FAST = {"u8": ("m8", "m16", "m16", "m32", "m32"), "jpeg": ("r8", "m16", "r16", "r16", "r32")}
STAGES = {"cal": range(30), "test": range(30, 330), "solo": range(30, 330, 20)}


def grid(mode, s):
    i = SIGMAS.index(s)
    return {
        "hb",
        "blender",
        "blender-native",
        MATCH[mode][i],
        FAST[mode][i],
        ("q4", "q8", "q8", "q16", "q16")[i],
    }


def rows(path):
    if path.with_suffix(".csv.gz").exists():
        with gzip.open(path.with_suffix(".csv.gz"), "rt", newline="") as f:
            return list(csv.DictReader(f))
    with path.with_suffix(".csv").open(newline="") as f:
        return list(csv.DictReader(f))


def quantile(a, q):
    x = sorted(a)
    loc = (len(x) - 1) * q
    k = int(loc)
    return x[k] + (loc - k) * (x[k + 1] - x[k])


def values(items, key):
    return [float(a[key]) for a in items]


def ratio_ci(ratios):
    import numpy as np

    samples = np.random.default_rng(651079).choice(ratios, (4000, len(ratios)), replace=True)
    return [float(x) for x in np.quantile(np.median(samples, axis=1), (0.025, 0.975))]


def check_settings(path, check_sources, expected_grid=grid):
    if check_sources:
        for line in (path / "sources.sha256").read_text().splitlines():
            sha, file = line.split()
            check(
                hashlib.sha256((ROOT / file).read_bytes()).hexdigest() == sha,
                "Source changed: " + file,
            )
    validation = path / "validated.json"
    if validation.exists() or path.resolve() == DATA.resolve():
        checks = json.loads(validation.read_text())
        check(len(checks) == 10 and max(r["max"] for r in checks) < 2e-5, "Blender pixel check")
    else:
        if not (path / "probes.json.gz").exists() and not (path / "probes.json").exists():
            print("This local run has no independent Blender executable check.")
    meta = json.loads((path / "settings.json").read_text())
    check(meta["threads"] == 1 and not meta["opencl"] and len(set(meta["cpus"])) == 4, "CPU setup")
    check(
        meta["archive_sha256"]
        == "9d0b9c463f6e35b6c62cc6a930ee2224f670b34c1df841a57670f9acf0f6c335",
        "DIV2K archive",
    )
    for mode in MATCH:
        for s in SIGMAS:
            check(set(meta["settings"][mode][str(s)]) == expected_grid(mode, s), "Frozen grid changed")
    return meta["cpus"]


def probes(path):
    raw = defaultdict(dict)
    for row in rows(path / "edges"):
        key = row["mode"], int(row["sigma"]), row["name"]
        raw[key][int(row["shift"])] = [float(row["x"]), float(row["y"])]
    out = {}
    for key, probes in raw.items():
        check(sorted(probes) == [0, 3, 8, 13, 16, 21, 25, 30], "Missing step measurements")
        scans = [v for pair in probes.values() for v in pair]
        err = [abs(x / key[1] - 1) for x in scans]
        out[key] = {
            "sigma_measured": median(scans),
            "width_mean_pct": 100 * mean(err),
            "width_max_pct": 100 * max(err),
            "width_ok": int(mean(err) <= 0.03 and max(err) <= 0.05),
        }
    return out


def collect(path, stage, cpus, expected_grid=grid):
    indices = STAGES[stage]
    sigmas = (16, 64) if stage == "solo" else SIGMAS
    keys = {(m, s, x) for m in MATCH for s in sigmas for x in expected_grid(m, s)}
    groups = defaultdict(list)
    for r in rows(path / stage):
        times = [float(r["t0"]), float(r["t1"])]
        if stage != "cal":
            times.append(float(r["t2"]))
        check(all(math.isfinite(v) and v > 0 for v in times), "Nonpositive trial")
        check(abs(median(times) - float(r["ms"])) <= 0.000011, "Incorrect time median")
        check(
            all(0 <= float(r[k]) <= 255 for k in ["psnr", "max", "p99", "edge_rmse"]),
            "Invalid quality",
        )
        check(float(r["filter"]) >= float(r["core"]) > 0, "Incorrect filter time")
        if r["mode"] == "jpeg":
            check(float(r["decode"]) > 0 and float(r["encode"]) > 0, "Codec timing")
        groups[r["mode"], int(r["sigma"]), r["name"]].append(r)
    check(set(groups) == keys, "Missing or extra methods")
    for batch in groups.values():
        check([int(r["i"]) for r in batch] == list(indices), "Wrong source pairing")
        check(
            all(
                int(r["cpu"]) == cpus[i % (1 if stage == "solo" else 4)]
                for i, r in enumerate(batch)
            ),
            "Worker mapping",
        )
    print(stage, len(groups) * len(indices), "paired records")
    return groups


def summarize(path, bootstrap, check_sources, expected_grid=grid, reference="hb"):
    cpus = check_settings(path, check_sources, expected_grid)
    widths = probes(path)
    summary = []
    pairs = []
    cal = {}
    for stage in STAGES:
        groups = collect(path, stage, cpus, expected_grid)
        for key, b in sorted(groups.items()):
            m, s, n = key
            info = {"stage": stage, "mode": m, "sigma": s, "method": n, "count": len(b)}
            for k in ["ms", "decode", "filter", "core", "encode", "psnr", "p99", "edge_rmse"]:
                info[k] = median(values(b, k)) if b[0][k] else ""
            summary.append(
                {
                    **info,
                    **widths[key],
                    "p10_ms": quantile(values(b, "ms"), 0.1),
                    "p90_ms": quantile(values(b, "ms"), 0.9),
                    "worst_error": max(values(b, "max")),
                }
            )
            if n == reference:
                continue
            h = m, s, reference
            a = groups[h]
            match, stats, ratios = compare(a, b, widths[h]["width_ok"] and widths[key]["width_ok"])
            if stage == "cal":
                cal[key] = match
            gaps = [float(x["psnr"]) - float(y["psnr"]) for x, y in zip(a, b)]
            within = [
                abs(db) <= 0.5
                and all(abs(float(x[k]) - float(y[k])) <= 0.25 for k in ("p99", "edge_rmse"))
                for x, y, db in zip(a, b, gaps)
            ]
            subset = [r for r, ok in zip(ratios, within) if ok]
            label = (
                "frozen"
                if n == MATCH[m][SIGMAS.index(s)]
                else "fast"
                if n == FAST[m][SIGMAS.index(s)]
                else "fine-grid"
                if n.startswith("q")
                else n
            )
            record = {
                "stage": stage,
                "mode": m,
                "sigma": s,
                "other": n,
                "setting": label,
                "count": len(a),
                "hb_ms": median(values(a, "ms")),
                "other_ms": info["ms"],
                "hb_psnr": median(values(a, "psnr")),
                "other_psnr": info["psnr"],
                "cal_pass": int(cal[key]),
                "split_pass": int(match),
                "both": int(cal[key] and match),
                **stats,
                "slower": sum(r < 1 for r in ratios),
                "ties": sum(r == 1 for r in ratios),
                "worse_05": sum(x < -0.5 for x in gaps),
                "better_05": sum(x > 0.5 for x in gaps),
                "n_within_025": sum(abs(x) <= 0.25 for x in gaps),
                "n_three_limits": len(subset),
                "subset_speed": median(subset) if len(subset) >= 30 else "",
                "ratio_p10": quantile(ratios, 0.1),
                "ratio_p90": quantile(ratios, 0.9),
            }
            if bootstrap:
                record["ci_low"], record["ci_high"] = ratio_ci(ratios)
            pairs.append(record)
    return summary, pairs


def materialize(path, records, write):
    def encode(x):
        return f"{x:.6f}" if isinstance(x, float) else str(x)

    if write:
        with path.open("w", newline="") as f:
            out = csv.DictWriter(f, fieldnames=records[0], lineterminator="\n")
            out.writeheader()
            out.writerows({k: encode(v) for k, v in r.items()} for r in records)
    else:
        expected = rows(path)
        check(len(expected) == len(records), "Wrong summary length")
        for r, row in zip(records, expected):
            for k, v in r.items():
                if isinstance(v, float):
                    check(abs(v - float(row[k])) < 0.0000011, f"{path.name} {k} mismatch")
                else:
                    check(str(v) == row[k], f"{path.name} {k} mismatch")


def audit_prototype(path):
    """Compare rounded error summaries only, after computing the independent results."""
    prototype = {}
    for r in rows(DATA.parent / "cpu-photos" / "test"):
        step = (4, 8, 8, 16, 16)[SIGMAS.index(int(r["sigma"]))]
        expected = {"u8": f"f{step}", "jpeg": f"f1.{step}"}.get(r["mode"])
        if r["name"] == expected:
            prototype[r["i"], r["mode"], r["sigma"]] = r
    deltas = defaultdict(list)
    for r in rows(path / "test"):
        if r["name"] == "hb":
            old = prototype.pop((r["i"], r["mode"], r["sigma"]))
            for k in ("psnr", "p99", "edge_rmse", "max"):
                deltas[k].append(abs(float(r[k]) - float(old[k])))
    check(not prototype and len(deltas["psnr"]) == 3000, "Missing fine-grid quality records")
    for k, v in deltas.items():
        print(f"{k}: {sum(x == 0 for x in v)}/3000 identical rounded values, max gap {max(v):.6f}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--data", type=Path, default=DATA)
    p.add_argument(
        "--audit-prototype", action="store_true", help="Compare old and new HyperBlur errors"
    )
    p.add_argument("--write", action="store_true", help="Generate summary and pairs with NumPy")
    p.add_argument(
        "--bootstrap", action="store_true", help="Check the 4000-draw paired intervals with NumPy"
    )
    p.add_argument(
        "--check-sources",
        action="store_true",
        help="Require exact source hashes at the measured revision",
    )
    args = p.parse_args()
    summary, pairs = summarize(args.data, args.bootstrap or args.write, args.check_sources)
    materialize(args.data / "summary.csv", summary, args.write)
    materialize(args.data / "pairs.csv", pairs, args.write)
    if args.audit_prototype:
        audit_prototype(args.data)
    for r in pairs:
        if r["stage"] == "test" and r["setting"] in ["frozen", "blender-native"]:
            print(
                f"{r['mode']:4} sigma {r['sigma']:2} vs {r['other']:14}  {r['speed']:.3f}x  match={r['both']}  wins={r['faster']}/{r['count']}"
            )


if __name__ == "__main__":
    main()
