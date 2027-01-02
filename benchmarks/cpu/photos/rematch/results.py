"""Audit and compare every timed method in the decoded-pixel rematch."""

import argparse
import gzip
import hashlib
import json
import math
from pathlib import Path
from statistics import mean, median

from lineup import SIGMAS, compact, frozen, lineup

from analyze import med, scores
from report import ROOT, STAGES, materialize, ratio_ci, rows
from selection import group, width_checks
from verify import check

BASE = ROOT / "benchmarks/results"
CURRENT = BASE / "cpu-dispatch/intel"
EARLIER = BASE / "cpu-contenders"
OUT = BASE / "cpu-rematch"
TARGETS = ("hb", "throughput", "fitted", "imagej")
QUALITY = ("psnr", "p99", "max", "edge_rmse")


def read(folder, filename):
    zipped = folder / (filename + ".gz")
    if zipped.exists():
        with gzip.open(zipped, "rt") as stream:
            return json.load(stream)
    return json.loads((folder / filename).read_text())


def metadata(path, check_sources):
    meta = read(path, "settings.json")
    old = read(EARLIER, "settings.json")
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
        check(meta[k] == old[k], "Environment change: " + k)
    check(len(set(meta["cpus"])) == 4 and len(meta["cpus"]) == 4, "Expected four cores")
    check(read(path, "selection.json") == frozen(), "Changed frozen list")
    files = (path / "sources.sha256").read_text().splitlines()
    # Compare against independently archived source fingerprints, then optionally
    # require the checkout to be exactly the updated implementation used for the measurements.
    for folder, use_native in [(CURRENT, True), (EARLIER, False)]:
        for line in (folder / "sources.sha256").read_text().splitlines():
            filename = line.split()[1]
            if (filename.startswith("native/cpu/") and use_native) or (
                not filename.startswith("native/cpu/") and not use_native
            ):
                check(line in files, "Unexpected source change: " + filename)
    if check_sources:
        for line in files:
            sha, fn = line.split()
            check(
                hashlib.sha256((ROOT / fn).read_bytes()).hexdigest() == sha,
                "Source changed: " + fn,
            )
    for prior, names in [
        (old, ["ij.jar", "PhotoBlur.class", "rust.so", "pyramid.so", "recursive.so"]),
        (
            read(CURRENT, "settings.json"),
            ["cpu/libhyperblur.so", "normalize.so", "blender/blender.so"],
        ),
    ]:
        same = [
            name
            for name in names
            if meta["binary_sha256"][name] == prior["binary_sha256"][name]
        ]
        print("Identical binary hashes:", same)
    for name in ["ij.jar", "PhotoBlur.class"]:
        check(
            meta["binary_sha256"][name] == old["binary_sha256"][name],
            "Unexpected Java build",
        )
    prior = read(CURRENT, "probes.json")
    probes = read(path, "probes.json")
    check(len(probes) == len(prior) == 10, "Blender control")
    for a, b in zip(probes, prior):
        check(all(a[k] == b[k] for k in ["source", "sigma", "h", "w"]), "Blender input")
        check(
            len(a["rgba"]) == 1024
            and max(abs(x - y) for x, y in zip(a["rgba"], b["rgba"])) < 2e-5,
            "Blender mismatch",
        )
    area = meta["area_validation"]
    grids = {(s, n) for s in SIGMAS for n in lineup(s) if n.startswith("area")}
    check(
        len(area) == len(grids) and {(r["sigma"], r["name"]) for r in area} == grids,
        "AVX2 checks",
    )
    check(
        all(0 <= r["max"] <= 1 and 0 <= r["mean"] < 0.01 for r in area),
        "Bad AVX2 reconstruction",
    )
    return meta["cpus"]


def parity(path):
    checks = read(path, "photos.json")
    pairs = {}
    for s, t in zip(SIGMAS, (4, 8, 8, 16, 16)):
        for key in ("hb", "throughput"):
            grid = (t, t)
            if key == "throughput":
                grid = {48: (16, 16), 96: (16, 32)}.get(s, grid)
            pairs[s, key] = f"area{grid[0]}x{grid[1]}"
    expected = {
        (i, s, n, other) for (s, n), other in pairs.items() for i in STAGES["test"]
    }
    check(
        len(checks) == len(expected) and {tuple(row[:4]) for row in checks} == expected,
        "Missing full frames",
    )
    check(all(0 <= row[-1] <= 1344 * 864 * 4 for row in checks), "Parity count")
    print(
        "Same-grid full frames",
        len(checks),
        "different bytes",
        sum(r[-1] for r in checks),
    )


def audit_controls(groups):
    for folder in [EARLIER, CURRENT]:
        prior = rows(folder / "test")
        same = total = 0
        for row in prior:
            if row.get("mode", "u8") != "u8":
                continue
            n = "fitted" if folder == EARLIER and row["name"] == "hb" else row["name"]
            now = groups[int(row["sigma"]), n][int(row["i"]) - 30]
            total += 1
            same += all(row[k] == now[k] for k in QUALITY)
        print(folder.name, "unchanged rounded quality", same, "of", total)
        check(
            total and same == total,
            "Control quality changed, investigate before reporting",
        )


def collect(path, stage, cpus):
    indices = STAGES[stage]
    strengths = (16, 64) if stage == "solo" else SIGMAS
    data = group(rows(path / stage))
    check(
        set(data) == {(s, n) for s in strengths for n in lineup(s)},
        "Incomplete " + stage,
    )
    for batch in data.values():
        check([int(r["i"]) for r in batch] == list(indices), "Photo pairing")
        for j, r in enumerate(batch):
            check(
                int(r["cpu"]) == cpus[j % (1 if stage == "solo" else 4)],
                "Core assignment",
            )
            t = [float(r[f"t{k}"]) for k in range(2 if stage == "cal" else 3)]
            check(
                all(math.isfinite(v) and v > 0 for v in t)
                and abs(median(t) - float(r["ms"])) < 0.000011,
                "Trial median",
            )
            check(all(0 <= float(r[k]) <= 255 for k in QUALITY), "Invalid error")
    if stage == "test":
        audit_controls(data)
    print(stage, len(data) * len(indices), "records")
    return data


def edges_and_widths(path):
    raw = rows(path / "edges")
    by_method = group(raw)
    check(
        set(by_method) == {(s, n) for s in SIGMAS for n in lineup(s)}, "Missing widths"
    )
    for batch in by_method.values():
        check(
            sorted(int(r["shift"]) for r in batch) == [0, 3, 8, 13, 16, 21, 25, 30],
            "Wrong phase",
        )
        check(
            all(0 < float(r[k]) < 200 for r in batch for k in ("x", "y")), "Step width"
        )
    return by_method, width_checks(raw)


def summarize(path, cpus, bootstrap):
    probes, widths = edges_and_widths(path)
    passed = {}
    summary = []
    pairs = []
    for stage in STAGES:
        groups = collect(path, stage, cpus)
        for (s, n), b in sorted(groups.items()):
            scans = [float(r[k]) for r in probes[s, n] for k in ("x", "y")]
            width_errors = [100 * abs(x / s - 1) for x in scans]
            info = {
                "stage": stage,
                "sigma": s,
                "name": n,
                "count": len(b),
                "ms": med(b, "ms"),
                "psnr": med(b, "psnr"),
                "p99": med(b, "p99"),
                "edge_rmse": med(b, "edge_rmse"),
                "worst": max(float(r["max"]) for r in b),
                "sigma_measured": median(scans),
                "mean_width_pct": mean(width_errors),
                "max_width_pct": max(width_errors),
                "width_ok": int(widths[s, n]),
            }
            summary.append(info)
            for ref in TARGETS:
                if n == ref:
                    continue
                a = groups[s, ref]
                ok, allowed, stats, ratios = scores(
                    a, b, widths[s, n] and widths[s, ref]
                )
                key = s, ref, n
                if stage == "cal":
                    passed[key] = (ok, allowed)
                row = dict(
                    stage=stage,
                    sigma=s,
                    reference=ref,
                    name=n,
                    count=len(b),
                    ref_ms=med(a, "ms"),
                    ms=info["ms"],
                    ref_psnr=med(a, "psnr"),
                    psnr=info["psnr"],
                    split_strict=int(ok),
                    both_strict=int(ok and passed[key][0]),
                    split_atleast=int(allowed),
                    both_atleast=int(allowed and passed[key][1]),
                    **stats,
                )
                if bootstrap:
                    row["ci_low"], row["ci_high"] = ratio_ci(ratios)
                pairs.append(row)
    return summary, pairs


def duel(path, cpus, bootstrap):
    groups = group(rows(path / "duel"))
    check(
        set(groups) == {(s, n) for s in SIGMAS for n in compact(s)},
        "Missing one-core methods",
    )
    for b in groups.values():
        check([int(r["i"]) for r in b] == list(STAGES["test"][::5]), "One-core pairing")
        for row in b:
            trials = [int(row[f"ns{k}"]) for k in range(9)]
            check(
                int(row["cpu"]) == cpus[0]
                and min(trials) > 0
                and median(trials) == int(row["median_ns"]),
                "One-core trials",
            )
    out = []
    for (s, n), b in sorted(groups.items()):
        for ref in ("hb", "throughput"):
            if ref == n:
                continue
            a = groups[s, ref]
            ratios = [int(y["median_ns"]) / int(x["median_ns"]) for x, y in zip(a, b)]
            row = {
                "sigma": s,
                "reference": ref,
                "name": n,
                "count": len(b),
                "ref_ms": med(a, "median_ns") / 1e6,
                "ms": med(b, "median_ns") / 1e6,
                "speed": median(ratios),
                "faster": sum(r > 1 for r in ratios),
            }
            if bootstrap:
                row["ci_low"], row["ci_high"] = ratio_ci(ratios)
            out.append(row)
    print("One core", sum(map(len, groups.values())), "records")
    return out


def category(name):
    if name in ("hb", "fitted", "throughput"):
        return "library"
    if name.startswith("area"):
        return "specialized"
    return "third_party"


def standings(info, lookup, target, s, rule):
    methods = lineup(s)
    # Exclude the duplicate throughput timing at identical settings.
    if s in (16, 32, 64):
        methods.remove("hb" if target == "throughput" else "throughput")

    def eligible(stage, name):
        if name == target:
            return info[stage, s, name]["width_ok"]
        r = lookup[stage, s, target, name]
        if rule == "all_photos":
            return r["both_strict"] and r["strict_images"] == r["count"]
        return r["both_" + rule]

    def fastest(names, stage):
        return min(names, key=lambda name: info[stage, s, name]["ms"], default="")

    for family in ("library", "specialized", "third_party", "all"):
        cal = [
            n for n in methods if family in ("all", category(n)) and eligible("cal", n)
        ]
        test = [n for n in cal if eligible("test", n)]
        chosen = fastest(cal, "cal")
        winner = fastest(test, "test")
        yield {
            "reference": target,
            "sigma": s,
            "rule": rule,
            "group": family,
            "cal_pick": chosen,
            "pick_test_ms": info["test", s, chosen]["ms"] if chosen else "",
            "pick_passed": int(chosen in test) if chosen else "",
            "qualifying": len(test),
            "test_fastest": winner,
            "test_ms": info["test", s, winner]["ms"] if winner else "",
        }


def rankings(summary, pairs):
    """Separate a calibration-only selection from the observed test minimum."""
    info = {(v["stage"], v["sigma"], v["name"]): v for v in summary}
    lookup = {(v["stage"], v["sigma"], v["reference"], v["name"]): v for v in pairs}
    out = []
    for target in TARGETS:
        for s in SIGMAS:
            for rule in ("strict", "atleast", "all_photos"):
                out.extend(standings(info, lookup, target, s, rule))
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--data", type=Path, default=OUT)
    p.add_argument("--write", action="store_true")
    p.add_argument("--bootstrap", action="store_true")
    p.add_argument("--check-sources", action="store_true")
    args = p.parse_args()
    folder = args.data
    cpus = metadata(folder, args.check_sources)
    parity(folder)
    bootstrap = args.write or args.bootstrap
    summary, pairs = summarize(folder, cpus, bootstrap)
    control = duel(folder, cpus, bootstrap)
    for name, records in [
        ("summary", summary),
        ("pairs", pairs),
        ("single", control),
        ("rankings", rankings(summary, pairs)),
    ]:
        materialize(folder / (name + ".csv"), records, args.write)
    for target in TARGETS:
        for s in SIGMAS:
            ref = next(
                r
                for r in summary
                if r["stage"] == "test" and r["sigma"] == s and r["name"] == target
            )
            batch = [
                r
                for r in pairs
                if r["stage"] == "test" and r["sigma"] == s and r["reference"] == target
            ]
            for gate in ("both_strict", "both_atleast"):
                valid = sorted(
                    [r for r in batch if r[gate]] + [ref], key=lambda r: r["ms"]
                )
                print(
                    target,
                    s,
                    gate,
                    " ".join(f"{r['name']}={r['ms']:.3f}" for r in valid),
                )


if __name__ == "__main__":
    main()
