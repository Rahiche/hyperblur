"""Recompute comparisons for both shipped area modes with the historical quality gates."""

import argparse
import gzip
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import report
from verify import check

BASE = report.DATA.parent
HOSTS = {"intel": "cpu-native", "amd": "cpu-amd", "arm": "cpu-arm"}


def grid(mode, sigma):
    return (report.grid(mode, sigma) - {"blender"}) | {"fitted", "throughput"}


def probe_data(folder):
    gz = folder / "probes.json.gz"
    if gz.exists():
        with gzip.open(gz, "rt") as f:
            return json.load(f)
    return json.loads((folder / "probes.json").read_text())


def audit(folder, host):
    meta = json.loads((folder / "settings.json").read_text())
    prev = BASE / HOSTS[host]
    earlier = json.loads((prev / "settings.json").read_text())
    for key in (
        "arch",
        "python",
        "numpy",
        "opencv",
        "ipp",
        "opencv_optimized",
        "archive_sha256",
    ):
        check(meta[key] == earlier[key], "Changed environment: " + key)
    expected = "area-neon" if host == "arm" else "area-avx2-fma"
    tests = json.loads((folder / "validation.json").read_text())
    options = {(s, n) for s in report.SIGMAS for n in ("hb", "throughput")}
    check(
        len(tests) == 10 and {(v["sigma"], v["mode"]) for v in tests} == options,
        "Missing grids",
    )
    for v in tests:
        s = v["sigma"]
        t = (4, 8, 8, 16, 16)[report.SIGMAS.index(s)]
        factors = [t, t]
        if v["mode"] == "throughput":
            factors = {48: [16, 16], 96: [16, 32]}.get(s, factors)
        check(
            v["grid"] == factors and v["backend"] == expected,
            "Unexpected grid or dispatch",
        )
        check(0 <= v["max"] <= 1 and 0 <= v["mean"] < 0.01, "Bad reconstruction")
    if "generic_check" in meta:
        check(
            meta["generic_check"].startswith(
                expected + " area-portable 216 in-place cases, max gap "
            ),
            "Bad generic run",
        )
        check(int(meta["generic_check"].split()[-1]) in (0, 1), "SIMD parity")
    ref = probe_data(BASE / "cpu-amd")
    fresh = probe_data(folder)
    check(len(fresh) == len(ref) == 10, "Blender sample count")
    peak = 0
    for a, b in zip(ref, fresh):
        for key in ("w", "h", "sigma", "source"):
            check(a[key] == b[key], "Blender probe input changed")
        check(len(b["rgba"]) == 1024, "Blender probe size")
        peak = max(peak, max(abs(x - y) for x, y in zip(a["rgba"], b["rgba"])))
    check(peak < 2e-5, "Blender probe mismatch")
    print(host, expected, "Blender max sampled gap", peak)

    # The fitted and OpenCV controls must reproduce the earlier recorded
    # quality for these exact photos, even though the timings are new.
    fields = ("psnr", "p99", "edge_rmse", "max")

    def quality_key(r):
        return (
            r["i"],
            r["mode"],
            r["sigma"],
            r["name"] if r["name"] != "fitted" else "hb",
        )

    old = {
        quality_key(r): r
        for r in report.rows(prev / "test")
        if r["name"] == "hb" or r["name"].startswith("q")
    }
    fresh = report.rows(folder / "test")
    for r in fresh:
        if r["name"] == "fitted" or r["name"].startswith("q"):
            ref = old.pop(quality_key(r))
            check(
                all(abs(float(r[k]) - float(ref[k])) <= 0.000011 for k in fields),
                "Changed control fidelity",
            )
    check(not old, "Incomplete control audit")
    # Identical grids at 16,32,64 are independently timed noise controls.
    default = {(r["i"], r["mode"], r["sigma"]): r for r in fresh if r["name"] == "hb"}
    for r in fresh:
        if r["name"] == "throughput" and r["sigma"] in ("16", "32", "64"):
            ref = default[r["i"], r["mode"], r["sigma"]]
            check(all(r[k] == ref[k] for k in fields), "Identical grids disagree")


def compare_default(folder):
    """Check the individual photos, including the largest gap hidden by a median."""
    data = {
        (r["mode"], r["sigma"], r["i"], r["name"]): r
        for r in report.rows(folder / "test")
        if r["name"] in ("hb", "throughput", "fitted")
    }
    metrics = ("psnr", "p99", "edge_rmse")
    for mode in ("u8", "jpeg"):
        gaps = []
        for s in report.SIGMAS:
            for i in report.STAGES["test"]:
                key = (mode, str(s), str(i))
                a, b = data[key + ("hb",)], data[key + ("fitted",)]
                gaps.append([abs(float(a[k]) - float(b[k])) for k in metrics])
        passed = sum(db <= 0.5 and max(p, edge) <= 0.25 for db, p, edge in gaps)
        maxima = " ".join(f"{k}={max(g):.5f}" for k, g in zip(metrics, zip(*gaps)))
        print(mode, "default vs fitted", f"{passed}/{len(gaps)} within limits,", maxima)
    # Only the optional speed grids have a previous specialized AVX2
    # measurement at all five strengths. Compare errors, never elapsed times.
    grids = dict(zip(report.SIGMAS, ("4x4", "8x8", "16x16", "16x16", "16x32")))
    earlier = report.rows(BASE / "cpu-contenders" / "test")
    matched = 0
    for row in earlier:
        if row["name"] != "area" + grids[int(row["sigma"])]:
            continue
        now = data["u8", row["sigma"], row["i"], "throughput"]
        matched += all(row[k] == now[k] for k in metrics + ("max",))
    print(f"{matched}/1500 fast records agree with specialized AVX2 to five decimals")
    return {
        key: tuple(r[k] for k in metrics + ("max",))
        for key, r in data.items()
        if key[-1] != "fitted"
    }


def analyze(folder, host, args):
    audit(folder, host)
    pairs = []
    for label, key in [("default", "hb"), ("fast", "throughput")]:
        summary, records = report.summarize(
            folder,
            args.write or args.bootstrap,
            args.check_sources,
            expected_grid=grid,
            reference=key,
        )
        for r in records:
            pairs.append({"plan": label, **r})
    report.materialize(folder / "summary.csv", summary, args.write)
    report.materialize(folder / "pairs.csv", pairs, args.write)
    for plan in ("default", "fast"):
        for mode in ("u8", "jpeg"):
            group = [
                r
                for r in pairs
                if r["stage"] == "test" and r["mode"] == mode and r["plan"] == plan
            ]
            for setting in ("fitted", "frozen", "blender-native"):
                matches = [r for r in group if r["setting"] == setting]
                check(len(matches) == 5, "Missing strengths")
                ratios = " ".join(
                    f"{r['speed']:.3f}{'' if r['both'] else '*'}" for r in matches
                )
                print(
                    host,
                    plan,
                    mode,
                    setting,
                    ratios,
                    sum(r["faster"] for r in matches),
                    "wins",
                )


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root", type=Path, default=BASE / "cpu-dispatch")
    p.add_argument("--host", choices=list(HOSTS))
    p.add_argument("--write", action="store_true")
    p.add_argument("--bootstrap", action="store_true")
    p.add_argument("--check-sources", action="store_true")
    args = p.parse_args()
    baseline = None
    for host in [args.host] if args.host else HOSTS:
        folder = args.root / host
        analyze(folder, host, args)
        items = compare_default(folder)
        if baseline is None:
            baseline = items
        else:
            check(items.keys() == baseline.keys(), "Missing cross-host comparison")
            equal = sum(v == baseline[k] for k, v in items.items())
            print(
                host, f"{equal}/{len(items)} identical rounded error records vs Intel"
            )
    print("* = aggregate quality check failed on calibration or test")


if __name__ == "__main__":
    main()
