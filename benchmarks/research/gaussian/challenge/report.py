"""Recreate and audit the tables. Run with PYTHONPATH=.. from the addendum directory."""

import csv
import gzip
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median

import numpy as np

from ablate import METHODS
from measure import MODES, SHORT, groups


def read(d, filename):
    path = d / filename
    with gzip.open(path, "rt") if path.suffix == ".gz" else path.open() as f:
        yield from csv.DictReader(f)


def key(r):
    return (r["scene"], int(r["sigma"]))


def ge(a, b):
    return float(a["psnr"]) >= float(b["psnr"]) and all(
        float(a[m]) <= float(b[m]) for m in ("p99", "edge", "peak")
    )


def scores(d, g):
    q = defaultdict(dict)
    for r in read(d, "quality_" + g + ".csv"):
        assert float(r["probe"]) < 1e-9
        assert r["method"] not in q[key(r)]
        q[key(r)][r["method"]] = r
    expected = {
        (v, s) for names, _, _, sigmas in groups(d, g) for v in names for s in sigmas
    }
    assert set(q) == expected
    assert all(set(a) == set(MODES[g][0]) for a in q.values())
    return q


def timing(d, g, seed, q):
    methods, n, scopes = MODES[g]
    t = defaultdict(lambda: defaultdict(lambda: defaultdict(dict)))
    for r in read(d, f"{g}_{seed}.csv.gz"):
        m, b, k, i = r["method"], r["scope"], key(r), int(r["trial"])
        ref = q[k][m]
        assert (r["w"], r["h"], r["sha"]) == (ref["w"], ref["h"], ref["sha"])
        assert i not in t[b][k][m]
        t[b][k][m][i] = float(r["ms"])
    assert set(scopes) == set(t)
    for cases in t.values():
        assert set(cases) == set(q)
        for a in cases.values():
            assert set(methods) == set(a)
            assert all(set(trials) == set(range(n)) for trials in a.values())
    return t


def verify(d, q):
    data = defaultdict(list)
    for r in read(d, "decisions.csv.gz"):
        data[(r["scene"], 64)].append(r)
    assert set(data) == set(q)
    wins = defaultdict(lambda: [0, 0, 0])
    for k, table in q.items():
        for m in SHORT:
            rows = data[k]
            assert len({(r["y"], r["x"], r["channel"]) for r in rows}) == len(rows)
            assert sum(r[m] != r["precise"] for r in rows) == int(
                table[m]["diff_precise"]
            )

            def wrong(r, method):
                return abs(int(r[method]) - float(r["reference"])) > 0.500000001

            delta = sum(wrong(r, m) - wrong(r, "precise") for r in rows)
            assert delta == int(table[m]["miss"]) - int(table["precise"]["miss"])
            for r in rows:
                if r[m] == r["rim"]:
                    continue
                wins[m][0] += wrong(r, m) and not wrong(r, "rim")
                wins[m][1] += wrong(r, "rim") and not wrong(r, m)
                wins[m][2] += 1
    print(
        "Direct disagreement audit", sum(map(len, data.values())), "distinct positions"
    )
    for m, v in wins.items():
        print("rim vs", m, "closer, farther, total differences", *v)


def quality_table(g, q, keys):
    print(
        "RGB values",
        sum(int(q[k]["precise"]["w"]) * int(q[k]["precise"]["h"]) * 3 for k in keys),
        "max probe gap",
        max(float(q[k]["precise"]["probe"]) for k in keys),
    )
    names = [r for r in ("precise", "guard", "balanced3") if r in MODES[g][0]]
    print(
        "method  median dB  minimum dB  max error  nonnearest  outer_misses  with_peak(vs "
        + ", ".join(names)
        + ")  sum(first secondary edge_queries first_cap_hits)"
    )
    for m in MODES[g][0]:
        rows = [q[k][m] for k in keys]

        def vals(col, rows=rows):
            return [float(r[col]) for r in rows]

        print(
            f"{m:11} {median(vals('psnr')):.7f} {min(vals('psnr')):.6f} {max(vals('peak')):.9f}",
            *[int(sum(vals(i))) for i in ("miss", "outer")],
            *[
                sum(ge(q[k][m], q[k][r]) for k in keys)
                for r in ["precise", "guard", "balanced3"]
                if r in MODES[g][0]
            ],
            *[
                int(sum(vals(i)))
                for i in ("first", "secondary", "edge_queries", "limit")
            ],
        )
    for m in ("rim", "tier3"):
        print(
            m,
            "failed vs Precise",
            [k for k in keys if not ge(q[k][m], q[k]["precise"])][:12],
        )
        print(
            m,
            "max losses dB p99 edge peak",
            *[
                max(
                    0,
                    max(
                        (float(q[k][m][col]) - float(q[k]["precise"][col])) * sgn
                        for k in keys
                    ),
                )
                for col, sgn in [("psnr", -1), ("p99", 1), ("edge", 1), ("peak", 1)]
            ],
        )
    if g == "native":
        for k in sorted(keys):
            print(
                k[0],
                "rim guard balanced3 progRim tier3 misses",
                *[
                    q[k][m]["miss"]
                    for m in ["rim", "guard", "balanced3", "progRim", "tier3"]
                ],
            )


def tables(d, g):
    q = scores(d, g)
    if g == "native":
        verify(d, q)
    seeds = [57411] if g == "controls" else [183373, 66239]
    tt = {seed: timing(d, g, seed, q) for seed in seeds}
    group = defaultdict(list)
    for k in q:
        group[k[1] if g == "width" else k[0] if g == "stress" else "all"].append(k)
    for label, keys in sorted(group.items()):
        print("\n", g, label, len(keys), "cases")
        quality_table(g, q, keys)
        for scope in MODES[g][2]:
            print(
                scope,
                "ms median-of-medians, pooled p95, max, count <= 16.6667ms. Each block is a seed",
                seeds,
            )
            for m in MODES[g][0]:
                cols = []
                for seed in seeds:
                    z = [list(tt[seed][scope][k][m].values()) for k in keys]
                    cols.append(
                        f"{median(map(median, z)):.3f} {np.quantile(z, 0.95):.3f} {np.max(z):.3f} {np.sum(np.array(z) <= 1000 / 60)}/{np.size(z)}"
                    )
                print(f"{m:11}", *cols)
            if g in ("native", "test", "controls"):
                for target in ("rim", "tier3"):
                    for m in (
                        "guard",
                        "thin",
                        "balRim",
                        "balanced3",
                        "progRim",
                        "single",
                        "centerRim",
                        "center3",
                        "precise",
                    ):
                        if m not in MODES[g][0]:
                            continue
                        res = []
                        for seed in seeds:
                            z = [tt[seed][scope][k] for k in keys]
                            ratios = [
                                median(a[m].values()) / median(a[target].values())
                                for a in z
                            ]
                            res.append(
                                f"{median(ratios):.4f} ({min(ratios):.3f}..{max(ratios):.3f}, {sum(v > 1 for v in ratios)}/{len(ratios)} wins)"
                            )
                        print(m, "/", target, *res)
                if g == "native" and scope == "once":
                    for k in sorted(keys):
                        print(
                            k[0],
                            "one-shot medians by seed, rim, tier3, balanced3, progRim, guard",
                            *[
                                ",".join(
                                    f"{median(tt[s][scope][k][m].values()):.3f}"
                                    for m in [
                                        "rim",
                                        "tier3",
                                        "balanced3",
                                        "progRim",
                                        "guard",
                                    ]
                                )
                                for s in seeds
                            ],
                        )
    return q


def steps(d):
    rows = list(read(d, "steps.csv"))
    assert len(rows) == len(SHORT) * 8 * 5
    for m in SHORT:
        e = np.array(
            [
                [
                    100 * abs(float(r[j]) / s - 1)
                    for r in rows
                    if r["method"] == m and int(r["sigma"]) == s
                    for j in ("x", "y")
                ]
                for s in (16, 32, 48, 64, 96)
            ]
        )
        comb = max(
            float(r[j])
            for r in rows
            if r["method"] == m and int(r["sigma"]) == 64
            for j in ("comb_x_peak", "comb_y_peak")
        )
        print(
            "edge width % maximum mean, individual maximum, comb error",
            m,
            e.mean(axis=1).max(),
            e.max(),
            comb,
        )
        assert e.mean(axis=1).max() <= 3 and e.max() <= 5 and comb <= 2


def old_results(q):
    old = Path(__file__).resolve().parents[1] / "results"
    count = 0
    for r in read(old, "quality_berkeley.csv.gz"):
        if r["method"] in ("thin", "precise", "guard") and r["sigma"] == "64":
            assert r["digest"] == q[key(r)][r["method"]]["sha"]
            count += 1
    assert count == 600
    print("Matched all 600 archived output hashes on the Berkeley subset.")


def controls(d):
    print("\nFixed-resolution and alternate projection control, same four photos")
    q = scores(d, "native")
    a = defaultdict(dict)
    for row in read(d, "quality_fixed.csv"):
        m, k = row["method"], key(row)
        assert float(row["probe"]) < 1e-9
        if m in q[k]:
            assert row["sha"] == q[k][m]["sha"]
        assert m not in a[k]
        a[k][m] = row
    assert set(q) == set(a)
    assert all(set(c) == set(METHODS) for c in a.values())
    MODES["fixed"] = (METHODS, 7, ("once",))
    quality_table("fixed", a, list(q))
    print(
        "Fixed-resolution once median of medians, pooled p95, paired time ratio to rim and tier3 for seeds 37013 and 55464"
    )
    timings = [timing(d, "fixed", seed, a)["once"] for seed in (37013, 55464)]
    for m in METHODS:
        cells = []
        for t in timings:
            x = [list(t[k][m].values()) for k in q]
            ratios = [
                median(
                    median(t[k][m].values()) / median(t[k][target].values()) for k in q
                )
                for target in ("rim", "tier3")
            ]
            cells.append(
                " ".join(
                    f"{v:.4f}"
                    for v in [median(map(median, x)), np.quantile(x, 0.95), *ratios]
                )
            )
        print(f"{m:11}", *cells)
    stats = defaultdict(dict)
    for row in read(d, "stages.csv.gz"):
        m, k, i = row["method"], (row["scene"], 64), int(row["trial"])
        if i == 6:
            assert row["sha"] == a[k][m]["sha"]
        assert i not in stats[k, m]
        stats[k, m][i] = [
            sum(float(row[j]) for j in ("reduce", "filter1", "filter2")),
            float(row["expand"]),
            float(row["pack"]),
        ]
    print(
        "Instrumented reused plans, ms, median of medians for input to knots, horizontal expansion, vertical expansion with packing and repairs"
    )
    for m in METHODS[1:]:
        assert all(set(stats[k, m]) == set(range(7)) for k in q)
        vals = np.array([list(stats[k, m].values()) for k in q])
        print(
            f"{m:11}", *(f"{v:.4f}" for v in np.median(np.median(vals, axis=1), axis=0))
        )


def compare(d):
    cases = list(read(d, "compare.csv"))
    lookup = {(v["scene"], v["method"]): v for v in read(d, "quality_fixed.csv")}
    for group in ("native", "test", "stress"):
        q = scores(d, group)
        for m in ("rim", "tier3"):
            rows = [r for r in cases if r["group"] == group and r["adaptive"] == m]
            assert len(rows) == len(q) and {(r["scene"], 64) for r in rows} == set(q)
            for r in rows:
                base = q[(r["scene"], 64)][m]
                assert (
                    r["adaptive_sha"][:24] == base["sha"]
                    and base["miss"] == r["total_misses_adaptive"]
                )
                if group == "native":
                    extra = lookup[r["scene"], r["fixed"]]
                    assert (
                        extra["sha"] == r["fixed_sha"][:24]
                        and extra["miss"] == r["total_misses_fixed"]
                    )
                assert int(r["diff"]) == sum(
                    int(r[t]) for t in ("better", "worse", "tied")
                )
            print(
                group,
                m,
                "vs",
                rows[0]["fixed"],
                "identical RGBA frames",
                sum(r["fixed_sha"] == r["adaptive_sha"] for r in rows),
                "/",
                len(rows),
                "RGB differences, adaptive misses, fixed misses",
                *[
                    sum(int(r[col]) for r in rows)
                    for col in ("diff", "total_misses_adaptive", "total_misses_fixed")
                ],
            )
    for m in ("balanced3", "rim", "tier3", "fine3"):
        for seed in (37013, 55464):
            v = [
                float(r["ms"])
                for r in read(d, f"fixed_{seed}.csv.gz")
                if r["method"] == m
            ]
            print(
                m,
                seed,
                "fixed once max and budget hits",
                max(v),
                sum(x <= 1000 / 60 for x in v),
                "/",
                len(v),
            )


def witness(d):
    rows = list(read(d, "counterexample.csv"))
    assert [int(r["sigma"]) for r in rows] == list(range(16, 97, 16))
    for r in rows:
        assert all(
            abs(float(r[m]) - float(r["ref"])) > 0.500000001
            for m in ("rim", "tier3", "precise", "balanced3")
        )
    print("Adversarial sign witness defeats all four methods for all six strengths.")


def main(d):
    for g in ["native", "test", "width", "stress", "controls"]:
        q = tables(d, g)
        if g == "test":
            old_results(q)
    controls(d)
    compare(d)
    witness(d)
    steps(d)
    print("PASS all rows, hashes, FFT probes, direct disagreement counts and timings")


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "results"))
