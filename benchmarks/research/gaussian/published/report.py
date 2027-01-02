"""Audit frozen study, and summarize per-case medians and paired ratios."""

import csv
import gzip
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median

import numpy as np

from extra import OPTIONS
from more import METHODS as ADDITIONAL
from protocol import JAVA, METHODS, SEEDS, TRIALS, inputs


def read(path):
    op = gzip.open if path.suffix == ".gz" else open
    with op(path, "rt") as f:
        return list(csv.DictReader(f))


def split(rows, key="method"):
    out = defaultdict(list)
    for r in rows:
        out[r[key]].append(r)
    return out


def case(r):
    return (r["scene"], int(r.get("sigma", 64)))


def stringent(a, b):
    return float(a["psnr"]) >= float(b["psnr"]) and all(
        float(a[k]) <= float(b[k]) for k in ("p99", "peak", "edge")
    )


def report(d):
    results = {}
    for group in [
        "main",
        "extra",
        "more",
        "validation",
        "train",
        "width",
        "control",
        "stress",
    ]:
        print("\n", group.upper())
        g = "main" if group in ["extra", "more"] else group
        cases = {(name, s) for photos, w, h, s in inputs(g) for name in photos}
        score = read(d / f"quality_{group}.csv")
        methods = (
            ADDITIONAL
            if group == "more"
            else OPTIONS
            if group == "extra"
            else METHODS[group] + (JAVA if group == "main" else ())
        )
        assert len(score) == len(cases) * len(methods)
        assert {(case(r), r["method"]) for r in score} == {
            (a, m) for a in cases for m in methods
        }
        for r in score:
            key = (group, case(r), r["method"])
            if group != "stress" and r["method"] != "blender":
                assert not int(r["alpha"])
                assert (r["sha"] == r["nearest_sha"]) == (int(r["different"]) == 0)
            if group in ("extra", "more") and r["method"] in ("strip", "lsStrip"):
                assert results["main", case(r), r["method"]]["sha"] == r["sha"]
            results[key] = r
        for scene in cases:
            assert len({r["nearest_sha"] for r in score if case(r) == scene}) == 1
        if group != "extra":
            print("probes max err", max(float(r["probes"]) for r in score))
        for s in sorted({s for n, s in cases}):
            allrows = split(r for r in score if int(r["sigma"]) == s)
            sample = allrows[methods[0]]
            n = sum(int(r["w"]) * int(r["h"]) * 3 for r in sample)
            print(
                "sigma",
                s,
                len(sample),
                "frames",
                n,
                "RGB",
                "ties within 1e-9",
                sum(int(r.get("near_ties", 0)) for r in sample)
                if group != "extra"
                else "see main",
            )
            print(
                "method       medianPSNR  minPSNR    peak         worstEdge    different      misses    ppm   outer   exactFrames    near?    total(first second last source limit)"
            )
            for m in methods:
                rows = allrows[m]

                def count(k, rows=rows):
                    return sum(int(r.get(k, 0)) for r in rows)

                def val(k, rows=rows):
                    return [float(r[k]) for r in rows]

                peak = max(val("peak"))
                ppm = count("miss") * 1e6 / n
                same = sum(int(r["different"]) == 0 for r in rows)
                near = (
                    "yes"
                    if ppm <= 1 and peak <= 0.50001 and count("outer") == 0
                    else "-"
                )
                print(
                    f"{m:11} {median(val('psnr')):10.7f} {min(val('psnr')):9.6f} {peak:12.9f} {max(val('edge')):11.7f} {count('different'):12} {count('miss'):10} {ppm:9.3f} {count('outer'):6} {same:10}/{len(rows):3}   {near:4}",
                    *[count(k) for k in ["first", "second", "last", "source", "limit"]],
                )
            if group == "main":
                for b in ["precise", "balanced3", "dct8", "dct10", "dct12", "fftd11"]:
                    print(
                        "passes strictly including ties against",
                        b,
                        *(
                            f"{m}={sum(stringent(r, results[group, case(r), b]) for r in allrows[m])}"
                            for m in ("tier3", "quick", "strip", "wide", "lsStrip")
                        ),
                    )
        if group == "stress":
            print("case method miss different peak ties")
            for r in score:
                if r["method"] in ("strip", "dct8", "fftd11"):
                    print(
                        r["scene"],
                        r["method"],
                        r["miss"],
                        r["different"],
                        r["peak"],
                        r["near_ties"],
                    )
    for group in [
        "main",
        "reuse",
        "java",
        "extra",
        "more",
        "width",
        "control",
        "stress",
    ]:
        seeds = {
            "java": [None],
            "extra": [2791, 7633],
            "more": [21307, 18103],
            "control": [9087],
        }.get(group, SEEDS)
        g = "main" if group in ["reuse", "java"] else group
        methods = (
            JAVA
            if group == "java"
            else ADDITIONAL
            if group == "more"
            else OPTIONS
            if group == "extra"
            else METHODS[group]
        )
        n = 4 if group in ("extra", "java") else 3 if group == "more" else TRIALS[group]
        for seed in seeds:
            print("\nTIMING", group, seed)
            rows = read(d / ("java.csv" if seed is None else f"{group}_{seed}.csv"))
            cases = {c for k, c, m in results if k == g}
            jobs = defaultdict(list)
            for r in rows:
                m = r["method"]
                c = case(r)
                if group != "java":
                    q = results[g, c, m]
                    assert all(q[k] == r[k] for k in ["w", "h", "sha"]), (group, c, m)
                jobs[c, m].append(r)
            assert set(jobs) == {(c, m) for m in methods for c in cases}
            for a in jobs.values():
                assert sorted(int(r["trial"]) for r in a) == list(range(n))
                if group == "java":
                    assert len({r["hash"] for r in a}) == 1
            for s in sorted({s for n0, s in cases}):
                data = sorted(c for c in cases if c[1] == s)
                print(
                    "sigma",
                    s,
                    "median-of-medians pooled_p95 max median_apply | per-photo ms",
                    *[c[0] for c in data],
                )
                times = {}
                for m in methods:
                    vals = [[float(r["ms"]) for r in jobs[c, m]] for c in data]
                    times[m] = np.median(vals, axis=1)
                    applies = [
                        median(float(r.get("apply_ms", "nan")) for r in jobs[c, m])
                        for c in data
                    ]
                    print(
                        f"{m:11} {median(times[m]):8.3f} {np.percentile(vals, 95):8.3f} {np.max(vals):8.3f} {median(applies):8.3f} |",
                        *(f"{v:.3f}" for v in times[m]),
                    )
                for a, b in [
                    ("dot", "strip"),
                    ("lsDot", "lsStrip"),
                    ("strip", "lsStrip"),
                    ("fftd11", "strip"),
                    ("fftd11", "lsStrip"),
                    ("dct9", "lsStrip"),
                    ("dct8Dot", "strip"),
                    ("dct8Dot", "lsStrip"),
                    ("dct8", "tier3"),
                    ("dct10", "tier3"),
                    ("dct12", "tier3"),
                    ("dct10", "strip"),
                    ("balanced3", "tier3"),
                ]:
                    if a in times and b in times:
                        ratios = times[a] / times[b]
                        print(
                            f"{a}/{b}: paired median {median(ratios):.4f} min {min(ratios):.4f} max {max(ratios):.4f}"
                        )
    print("\nADDITIONAL CHECKS")
    w = read(d / "witness.csv")
    assert len(w) == 110
    for m, a in split(w, "strategy").items():
        print(
            m,
            "wrong center",
            sum(round(float(r["target"])) != int(r["value"]) for r in a),
            "of",
            len(a),
        )
    bounds = {r["sigma"]: float(r["total"]) for r in read(d / "bound.csv")}
    for s, a in split(read(d / "diagnostic.csv.gz"), "sigma").items():
        errs = [
            max(abs(float(r[k]) - float(r["reference"])) for r in a)
            for k in ("initial", "coarse", "previous", "strip")
        ]
        assert errs[-1] < bounds[s] + 1.0e-9
        print(
            s,
            len(a),
            "max errors initial coarse previous strip",
            *errs,
            "bound",
            bounds[s],
        )
    spatial = read(d / "spatial.csv")
    assert len(spatial) == 45
    print("spatial tests with nonnearest values")
    for m, a in split(spatial).items():
        bad = sum(int(r["different"]) for r in a)
        if bad:
            print(
                m,
                bad,
                "max excess over half",
                max(float(r["max_over_half"]) for r in a),
            )
    additional(d, results)
    print("timed digests checked, plan counts and score coverage passed")


def additional(d, results):
    spatial = [r for r in read(d / "sections.csv") if r["method"] == "vyv5"]
    assert len(spatial) == 3 and all(int(r["different"]) == 0 for r in spatial)
    print(
        "factored VYV5 matched", sum(int(r["values"]) for r in spatial), "direct bytes"
    )
    direct = read(d / "direct.csv")
    for r in direct:
        unit = int(r["unit"])
        for k in ("lower_numerator", "upper_numerator"):
            assert (int(r[k]) + unit // 2) // unit == int(r["nearest"])
    print(
        len(direct),
        "checked intervals. Disagreements",
        *(
            f"{m}={sum(r[m] != r['nearest'] for r in direct)}"
            for m in ["strip", "lsStrip", "tier3", "dct10", "fftd11"]
        ),
    )
    for m in ("strip", "lsStrip", "wide", "tier3", "dct10", "fftd11"):
        rs = [
            r
            for (g, c, k), r in results.items()
            if g in ("main", "width", "validation", "train") and k == m
        ]
        print(
            m,
            len(rs),
            "photo cases",
            sum(int(r["w"]) * int(r["h"]) * 3 for r in rs),
            "values",
            sum(int(r["different"]) for r in rs),
            "different",
            sum(int(r["miss"]) for r in rs),
            "misses",
        )
    for seed in [11123, 35877]:
        f = read(d / f"fallback_{seed}.csv")
        assert len(f) == 78
        print("fallback", seed)
        for group, rows in split(f, "group").items():
            vals = {}
            for m, a in split(rows).items():
                vals[m] = {}
                for scene, visits in sorted(split(a, "scene").items()):
                    assert sorted(int(r["trial"]) for r in visits) == [0, 1, 2]
                    for r in visits:
                        key = (
                            ("fftd11" if int(r["redo"]) else "lsStrip")
                            if m == "fallback"
                            else m
                        )
                        assert (
                            r["sha"]
                            == results[
                                ("more" if m == "dct9" else group), (scene, 64), key
                            ]["sha"]
                        )
                    vals[m][scene] = median(float(r["ms"]) for r in visits)
                print(
                    group,
                    m,
                    "redo",
                    sum(int(r["redo"]) for r in a),
                    f"median {median(vals[m].values()):.3f}",
                    "max {:.3f}".format(max(float(r["ms"]) for r in a)),
                    *[f"{scene} {v:.3f}" for scene, v in vals[m].items()],
                )
            if group == "main":
                for m in ("fallback", "tier3"):
                    ratio = [v / vals[m][n] for n, v in vals["dct9"].items()]
                    print(
                        "dct9/" + m,
                        f"median {median(ratio):.3f} min {min(ratio):.3f} max {max(ratio):.3f}",
                    )


if __name__ == "__main__":
    report(Path(sys.argv[1]) if len(sys.argv) > 1 else Path("results"))
