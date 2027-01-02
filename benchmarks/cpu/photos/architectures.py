"""Check all three hardware runs, including the Arm Blender sample comparison."""

import argparse
import gzip
import json
import math

import report
from verify import check

BASE = report.DATA.parent
HOSTS = {"Intel": report.DATA, "AMD": BASE / "cpu-amd", "Arm": BASE / "cpu-arm"}


def crosscheck():
    def read(host):
        with gzip.open(HOSTS[host] / "probes.json.gz", "rt") as f:
            return json.load(f)

    amd, arm = read("AMD"), read("Arm")
    keys = [(w, h, s) for w, h in ((384, 288), (1344, 864)) for s in report.SIGMAS]
    check(len(amd) == len(arm) == len(keys), "Missing Blender probes")
    peak = exact = 0
    for a, b, key in zip(amd, arm, keys):
        for record in (a, b):
            check(tuple(record[k] for k in ("w", "h", "sigma")) == key, "Wrong probe")
            check(
                len(record["rgba"]) == 1024
                and all(math.isfinite(x) for x in record["rgba"]),
                "Bad pixels",
            )
        check(a["source"] == b["source"], "Mismatched Blender source")
        exact += a["output"] == b["output"]
        peak = max(peak, max(abs(x - y) for x, y in zip(a["rgba"], b["rgba"])))
    check(peak < 2e-5, "Blender probes diverge")
    print(
        f"AMD/Arm Blender probes: {exact}/10 identical full hashes, sampled peak {peak:.9g}"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--bootstrap", action="store_true", help="Recompute photo intervals with NumPy"
    )
    parser.add_argument(
        "--check-sources", action="store_true", help="Check the exact measured revision"
    )
    args = parser.parse_args()
    sources = set((report.DATA / "sources.sha256").read_text().splitlines())
    ref = json.loads((report.DATA / "settings.json").read_text())
    for host, path in HOSTS.items():
        print(host)
        check(
            sources <= set((path / "sources.sha256").read_text().splitlines()),
            "Different measured sources",
        )
        meta = json.loads((path / "settings.json").read_text())
        check(
            meta["arch"] == ("aarch64" if host == "Arm" else "x86_64"),
            "Wrong architecture",
        )
        for key in (
            "opencv",
            "numpy",
            "python",
            "archive_sha256",
            "settings",
            "opencv_optimized",
        ):
            check(meta[key] == ref[key], "Settings differ: " + key)
        if host != "Arm":
            check((path / "validated.json").exists(), "Missing x86 Blender validation")
        summary, pairs = report.summarize(path, args.bootstrap, args.check_sources)
        report.materialize(path / "summary.csv", summary, False)
        report.materialize(path / "pairs.csv", pairs, False)
        for mode in ("u8", "jpeg"):
            for setting in ("frozen", "blender-native", "fast"):
                selected = [
                    r
                    for r in pairs
                    if r["stage"] == "test"
                    and r["mode"] == mode
                    and r["setting"] == setting
                ]
                print(
                    mode,
                    setting,
                    " ".join(
                        f"{r['speed']:.3f}{'' if r['both'] else '*'}" for r in selected
                    ),
                    sum(r["faster"] for r in selected),
                    "wins / 1500",
                )
        print("* = failed aggregate quality check on at least one split")
    crosscheck()


if __name__ == "__main__":
    main()
