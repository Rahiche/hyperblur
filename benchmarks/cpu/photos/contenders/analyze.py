"""Rebuild all contender metrics from the timing and error records."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path
from statistics import mean, median

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from report import ROOT, STAGES, materialize, quantile, ratio_ci, rows
from selection import SIGMAS, group, menu, select, width_checks
from verify import check, compare

RESULTS = ROOT / "benchmarks/results/cpu-contenders"


def med(batch, key):
    return median(float(r[key]) for r in batch)


def scores(a, b, width_ok):
    match, stats, ratios = compare(a, b, width_ok)
    db = [float(x["psnr"]) - float(y["psnr"]) for x, y in zip(a, b)]
    p99 = [float(y["p99"]) - float(x["p99"]) for x, y in zip(a, b)]
    edge = [float(y["edge_rmse"]) - float(x["edge_rmse"]) for x, y in zip(a, b)]
    # Positive deltas here mean that the challenger was less accurate.
    noninferior = (
        width_ok
        and median(db) <= 0.5
        and quantile(db, 0.9) <= 1.5
        and median(p99) <= 0.25
        and median(edge) <= 0.25
    )
    paired = [
        abs(d) <= 0.5 and abs(p) <= 0.25 and abs(e) <= 0.25
        for d, p, e in zip(db, p99, edge)
    ]
    within = [d <= 0.5 and p <= 0.25 and e <= 0.25 for d, p, e in zip(db, p99, edge)]
    stats.update(
        slower=sum(r < 1 for r in ratios),
        ties=sum(r == 1 for r in ratios),
        strict_images=sum(paired),
        rival_faster_strict=sum(ok and r < 1 for ok, r in zip(paired, ratios)),
        strict_subset_speed=(
            median(r for r, ok in zip(ratios, paired) if ok)
            if sum(paired) >= 30
            else ""
        ),
        rival_ok_images=sum(within),
        rival_faster_no_loss=sum(
            d <= 0 and p <= 0 and e <= 0 and r < 1
            for d, p, e, r in zip(db, p99, edge, ratios)
        ),
        close_025=sum(
            abs(d) <= 0.25 and abs(p) <= 0.25 and abs(e) <= 0.25
            for d, p, e in zip(db, p99, edge)
        ),
        rival_faster_ok=sum(ok and r < 1 for ok, r in zip(within, ratios)),
        hb_better_05=sum(d > 0.5 for d in db),
        rival_better_05=sum(d < -0.5 for d in db),
        signed_db90=quantile(db, 0.9),
        signed_p99=median(p99),
        signed_edge=median(edge),
    )
    return match, noninferior, stats, ratios


def analyze(path, bootstrap, check_sources):
    meta = json.loads((path / "settings.json").read_text())
    check(
        meta["arch"] == "x86_64"
        and meta["threads"] == 1
        and not meta["opencl"]
        and len(set(meta["cpus"])) == 4,
        "CPU configuration",
    )
    ref = ROOT / "benchmarks/results/cpu-native"
    prev = json.loads((ref / "settings.json").read_text())
    for key in ["archive_sha256", "numpy", "opencv", "python"]:
        check(meta[key] == prev[key], "Different software or archive")
    sources = (path / "sources.sha256").read_text().splitlines()
    for row in (ref / "sources.sha256").read_text().splitlines():
        if (
            "native/cpu/" in row
            or "manifest.csv" in row
            or row.endswith(("run.py", "study.py"))
        ):
            check(row in sources, "Unmatched earlier source " + row)
    if check_sources:
        for row in sources:
            sha, file = row.split()
            check(
                hashlib.sha256((ROOT / file).read_bytes()).hexdigest() == sha,
                "Changed " + file,
            )
    cal = rows(path / "cal")
    edges = rows(path / "edges")
    widths = width_checks(edges)
    checks = group(edges)
    expected = {(s, n) for s in SIGMAS for n in menu(s)}
    area = meta["area_validation"]
    grids = {(s, n) for s, n in expected if n.startswith("area")}
    check(
        len(area) == len(grids) and {(v["sigma"], v["name"]) for v in area} == grids,
        "Missing AVX2 grid comparisons",
    )
    check(
        all(0 <= v["max"] <= 1 and 0 <= v["mean"] < 0.01 for v in area),
        "AVX2 numerical check",
    )
    check(
        set(checks) == expected and set(group(cal)) == expected,
        "Incomplete calibration",
    )
    for batch in checks.values():
        check(
            sorted(int(r["shift"]) for r in batch) == [0, 3, 8, 13, 16, 21, 25, 30],
            "Width phases",
        )
        check(
            all(
                math.isfinite(float(r[k])) and float(r[k]) > 0
                for r in batch
                for k in ("x", "y")
            ),
            "Bad width",
        )
    selected = select(cal, edges)
    check(
        selected == json.loads((path / "selection.json").read_text()),
        "Calibration choices",
    )
    # Check that the test set was evaluated at the original precision and settings.
    control = {
        (r["i"], r["sigma"], r["name"]): r
        for r in rows(ref / "test")
        if r["mode"] == "u8" and (r["name"] == "hb" or r["name"].startswith("q"))
    }
    summary = []
    baselines = {}
    for stage, indices in STAGES.items():
        groups = group(cal if stage == "cal" else rows(path / stage))
        if stage != "cal":
            expected = {
                (int(s), n)
                for s, names in selected.items()
                if stage == "test" or s in ("16", "64")
                for n in names
            }
        check(set(groups) == expected, "Wrong selection")
        for (s, n), b in sorted(groups.items()):
            check(
                [int(r["i"]) for r in b] == list(indices), "Missing or duplicate image"
            )
            for j, r in enumerate(b):
                check(
                    int(r["cpu"]) == meta["cpus"][j % (1 if stage == "solo" else 4)],
                    "CPU mapping",
                )
                t = [float(r[f"t{k}"]) for k in range(2 if stage == "cal" else 3)]
                check(
                    all(math.isfinite(v) and v > 0 for v in t)
                    and abs(median(t) - float(r["ms"])) < 0.000011,
                    "Trial",
                )
                for key in ("psnr", "p99", "edge_rmse", "max"):
                    check(0 <= float(r[key]) <= 255, "Bad error")
                    if stage == "test" and (n == "hb" or n.startswith("q")):
                        old = control[r["i"], r["sigma"], n]
                        check(
                            abs(float(old[key]) - float(r[key])) < 0.000011,
                            "Different original control quality",
                        )
            a = groups[s, "hb"]
            width = widths[s, "hb"] and widths[s, n]
            ok, atleast, stats, ratios = scores(a, b, width)
            if stage == "cal":
                baselines[s, n] = (ok, atleast)
            scans = [float(r[k]) for r in checks[s, n] for k in ("x", "y")]
            row = {
                "stage": stage,
                "sigma": s,
                "name": n,
                "count": len(b),
                "hb_ms": med(a, "ms"),
                "ms": med(b, "ms"),
                "hb_psnr": med(a, "psnr"),
                "psnr": med(b, "psnr"),
                "p99": med(b, "p99"),
                "edge_rmse": med(b, "edge_rmse"),
                "worst": max(float(r["max"]) for r in b),
                "sigma_measured": median(scans),
                "mean_width_pct": 100 * mean(abs(m / s - 1) for m in scans),
                "max_width_pct": 100 * max(abs(m / s - 1) for m in scans),
                "width_ok": int(width),
                "split_strict": int(ok),
                "both_strict": int(ok and baselines[s, n][0]),
                "split_atleast": int(atleast),
                "both_atleast": int(atleast and baselines[s, n][1]),
                **stats,
            }
            if bootstrap:
                row["ci_low"], row["ci_high"] = ratio_ci(ratios)
            summary.append(row)
        print(stage, sum(len(x) for x in groups.values()), "verified records")
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, default=RESULTS)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--bootstrap", action="store_true")
    parser.add_argument("--check-sources", action="store_true")
    args = parser.parse_args()
    summary = analyze(args.data, args.write or args.bootstrap, args.check_sources)
    materialize(args.data / "summary.csv", summary, args.write)
    for s in SIGMAS:
        cand = [r for r in summary if r["stage"] == "test" and r["sigma"] == s]
        for kind in ("both_strict", "both_atleast"):
            matches = sorted((r for r in cand if r[kind]), key=lambda r: r["ms"])
            print(s, kind, " ".join(f"{r['name']}={r['ms']:.3f}" for r in matches))


if __name__ == "__main__":
    main()
