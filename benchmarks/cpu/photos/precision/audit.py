"""Recompute precision rankings, strict per-photo checks and full-frame comparisons."""

import argparse
import hashlib
import math
from pathlib import Path
from statistics import mean, median

from policy import SIGMAS, frozen, menu
from results import QUALITY, OUT as PREVIOUS, read
from analyze import med, scores
from report import ROOT, STAGES, materialize, ratio_ci, rows
from selection import group, width_checks
from verify import check

OUT = ROOT / "benchmarks/results/cpu-precision"
TARGETS = ("imagej", "imagej-tight")
RGB = 1344 * 864 * 3


def validate(path, sources):
    meta = read(path, "settings.json")
    prior = read(PREVIOUS, "settings.json")
    check(read(path, "selection.json") == frozen(), "Lineup changed")
    for k in (
        "system",
        "arch",
        "threads",
        "opencl",
        "ipp",
        "archive_sha256",
        "python",
        "numpy",
        "opencv",
    ):
        check(meta[k] == prior[k], "Environment change: " + k)
    cpus = meta["cpus"]
    check(len(cpus) == len(set(cpus)) == 4, "Worker count")
    for name in ("ij.jar", "PhotoBlur.class"):
        check(meta["binary_sha256"][name] == prior["binary_sha256"][name], name)
    lines = (path / "sources.sha256").read_text().splitlines()
    for item in (PREVIOUS / "sources.sha256").read_text().splitlines():
        filename = item.split()[1]
        if not filename.startswith("native/") and not filename.endswith("/duel.py"):
            check(item in lines, "Competitor source changed: " + filename)
    if sources:
        for item in lines:
            digest, filename = item.split()
            check(
                hashlib.sha256((ROOT / filename).read_bytes()).hexdigest() == digest,
                filename,
            )
    probes = read(path, "probes.json")
    old = read(PREVIOUS, "probes.json")
    check(len(probes) == len(old) == 10, "Blender probes")
    for a, b in zip(probes, old):
        check(all(a[k] == b[k] for k in ("source", "sigma", "h", "w")), "Probe input")
        check(
            len(a["rgba"]) == 1024
            and max(abs(x - y) for x, y in zip(a["rgba"], b["rgba"])) < 2e-5,
            "Blender probe",
        )
    area = meta["area_validation"]
    grids = {(s, n) for s in SIGMAS for n in menu(s) if n.startswith("area")}
    check(
        len(area) == len(grids) and {(r["sigma"], r["name"]) for r in area} == grids,
        "AVX2 grids",
    )
    check(all(0 <= r["max"] <= 1 and 0 <= r["mean"] < 0.01 for r in area), "AVX2 check")
    return cpus


def verify_rows(path, stage, cpus):
    ids = list(STAGES[stage])
    strengths = (16, 64) if stage == "solo" else SIGMAS
    groups = group(rows(path / stage))
    check(
        set(groups) == {(s, n) for s in strengths for n in menu(s)}, stage + " methods"
    )
    for batch in groups.values():
        check([int(r["i"]) for r in batch] == ids, "Photo pairing")
        for j, row in enumerate(batch):
            check(
                int(row["cpu"]) == cpus[j % (1 if stage == "solo" else 4)], "Affinity"
            )
            times = [float(row[f"t{k}"]) for k in range(2 if stage == "cal" else 3)]
            check(
                min(times) > 0
                and all(math.isfinite(t) for t in times)
                and abs(median(times) - float(row["ms"])) < 0.000011,
                "Trial times",
            )
            check(all(0 <= float(row[k]) <= 255 for k in QUALITY), "Invalid error")
    if stage == "test":
        controls = rows(PREVIOUS / stage)
        check(len(controls) == 30900, "Original controls")
        for r in controls:
            current = groups[int(r["sigma"]), r["name"]][int(r["i"]) - 30]
            check(
                all(round(float(current[k]), 5) == float(r[k]) for k in QUALITY),
                f"Quality changed on {r['i']} {r['sigma']} {r['name']}",
            )
    print(stage, sum(map(len, groups.values())), "verified records")
    return groups


def margins(method, target):
    # Positive is better for the challenger. Compare unrounded values.
    return {
        k: (float(method[k]) - float(target[k])) * (1 if k == "psnr" else -1)
        for k in QUALITY
    }


def no_loss(batch, reference):
    diffs = [margins(a, b) for a, b in zip(batch, reference)]
    three = [all(d[k] >= 0 for k in ("psnr", "p99", "edge_rmse")) for d in diffs]
    results = dict(
        no_loss=sum(three), with_peak=sum(min(d.values()) >= 0 for d in diffs)
    )
    for k in QUALITY:
        values = [d[k] for d in diffs]
        results["better_" + k] = sum(x > 0 for x in values)
        results["tied_" + k] = values.count(0.0)
        results["min_" + k] = format(min(values), ".12g")
        results["median_" + k] = format(median(values), ".12g")
    return results


def full_frame(path, groups):
    records = group(rows(path / "full"))
    check(
        set(records) == {(s, n) for s in SIGMAS for n in ("precise", *TARGETS)},
        "Full coverage",
    )
    summary = []
    for (s, n), batch in sorted(records.items()):
        check(
            [int(r["i"]) for r in batch] == list(STAGES["test"]), "Full photo pairing"
        )
        for r, old in zip(batch, groups[s, n]):
            check(0 <= float(r["oracle_gap"]) < 1e-9, "FFT disagreement")
            check(
                all(float(r["sample_" + k]) == float(old[k]) for k in QUALITY),
                "Replayed output",
            )
            check(all(0 <= float(r[k]) <= 255 for k in QUALITY), "Full scores")
            check(0 <= int(r["nonnearest"]) <= RGB, "Rounding count")
        summary.append(
            dict(
                sigma=s,
                name=n,
                count=len(batch),
                **{k: med(batch, k) for k in QUALITY},
                peak=max(float(r["max"]) for r in batch),
                channels=RGB * len(batch),
                nonnearest=sum(int(r["nonnearest"]) for r in batch),
                max_oracle_gap=format(
                    max(float(r["oracle_gap"]) for r in batch), ".5g"
                ),
            )
        )
    checks = [
        dict(
            sigma=s,
            target=t,
            count=len(records[s, t]),
            **no_loss(records[s, "precise"], records[s, t]),
        )
        for t in TARGETS
        for s in SIGMAS
    ]
    return summary, checks


def summarize(path, cpus, bootstrap):
    raw = rows(path / "edges")
    probes, widths = group(raw), width_checks(raw)
    check(set(probes) == {(s, n) for s in SIGMAS for n in menu(s)}, "Incomplete widths")
    for batch in probes.values():
        check(
            sorted(int(r["shift"]) for r in batch) == [0, 3, 8, 13, 16, 21, 25, 30],
            "Probe phases",
        )
        check(
            all(0 < float(r[k]) < 200 for r in batch for k in ("x", "y")),
            "Width values",
        )
    summary, pairs, quality = [], [], []
    for stage in STAGES:
        groups = verify_rows(path, stage, cpus)
        if stage == "test":
            full, checks = full_frame(path, groups)
        for (s, n), batch in sorted(groups.items()):
            values = [float(r[k]) for r in probes[s, n] for k in ("x", "y")]
            errors = [100 * abs(x / s - 1) for x in values]
            info = dict(
                stage=stage,
                sigma=s,
                name=n,
                count=len(batch),
                ms=med(batch, "ms"),
                **{k: med(batch, k) for k in QUALITY},
                peak=max(float(r["max"]) for r in batch),
                width=median(values),
                mean_width_pct=mean(errors),
                max_width_pct=max(errors),
                width_ok=int(widths[s, n]),
            )
            summary.append(info)
            for target in TARGETS:
                ref = groups[s, target]
                ok, _, stats, _ = scores(ref, batch, widths[s, n] and widths[s, target])
                quality.append(
                    dict(
                        stage=stage,
                        sigma=s,
                        target=target,
                        name=n,
                        count=len(batch),
                        ms=info["ms"],
                        aggregate=int(ok),
                        within=stats["strict_images"],
                        **no_loss(batch, ref),
                    )
                )
            if n == "precise":
                continue
            ref = groups[s, "precise"]
            ok, _, stats, speeds = scores(
                ref, batch, widths[s, n] and widths[s, "precise"]
            )
            pair = dict(
                stage=stage,
                sigma=s,
                name=n,
                count=len(batch),
                precise_ms=med(ref, "ms"),
                ms=info["ms"],
                speed=stats["speed"],
                precise_faster=stats["faster"],
                ties=stats["ties"],
                precise_psnr=med(ref, "psnr"),
                psnr=info["psnr"],
                paired_db_gain=stats["db"],
                aggregate=int(ok),
                within=stats["strict_images"],
            )
            if bootstrap:
                pair["ci_low"], pair["ci_high"] = ratio_ci(speeds)
            pairs.append(pair)
    return summary, pairs, quality, full, checks


def ranking(s, t, rule, scores, widths):
    def row(stage, n):
        return scores[stage, s, t, n]

    def eligible(stage, n):
        a = row(stage, n)
        if rule == "unrestricted":
            return True
        if not widths[s, n] or not widths[s, t]:
            return False
        if rule in ("within", "aggregate") and not a["aggregate"]:
            return False
        return rule == "aggregate" or a[rule] == a["count"]

    names = [n for n in menu(s) if not (s in (16, 32, 64) and n == "throughput")]
    cal = [n for n in names if eligible("cal", n)]
    test = [n for n in cal if eligible("test", n)]
    pick = min(cal, key=lambda n: row("cal", n)["ms"])
    winner = min(test, key=lambda n: row("test", n)["ms"])
    return {
        "target": t,
        "sigma": s,
        "rule": rule,
        "cal_pick": pick,
        "pick_passed": int(pick in test),
        "qualifiers": " ".join(sorted(test)),
        "fastest": winner,
        "ms": row("test", winner)["ms"],
    }


def rankings(summary, quality):
    widths = {(r["sigma"], r["name"]): r["width_ok"] for r in summary}
    scores = {(r["stage"], r["sigma"], r["target"], r["name"]): r for r in quality}
    for t in TARGETS:
        for s in SIGMAS:
            for rule in ("no_loss", "with_peak", "within", "aggregate", "unrestricted"):
                yield ranking(s, t, rule, scores, widths)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--data", type=Path, default=OUT)
    p.add_argument("--write", action="store_true")
    p.add_argument("--bootstrap", action="store_true")
    p.add_argument("--check-sources", action="store_true")
    args = p.parse_args()
    if args.write and not args.bootstrap:
        p.error("--write requires --bootstrap to retain confidence intervals")
    path = args.data
    cpus = validate(path, args.check_sources)
    summary, pairs, quality, full, checks = summarize(path, cpus, args.bootstrap)
    ranks = list(rankings(summary, quality))
    for name, values in [
        ("summary", summary),
        ("pairs", pairs),
        ("quality", quality),
        ("full-summary", full),
        ("full-quality", checks),
        ("rankings", ranks),
    ]:
        materialize(path / (name + ".csv"), values, args.write)
    for t in TARGETS:
        for s in SIGMAS:
            match = next(
                a
                for a in quality
                if (a["stage"], a["sigma"], a["target"], a["name"])
                == ("test", s, t, "precise")
            )
            whole = next(a for a in checks if a["sigma"] == s and a["target"] == t)
            best = next(
                a
                for a in ranks
                if a["target"] == t and a["sigma"] == s and a["rule"] == "no_loss"
            )
            print(
                t,
                s,
                "no loss",
                match["no_loss"],
                "full",
                whole["no_loss"],
                "fastest",
                best["fastest"],
            )


if __name__ == "__main__":
    main()
