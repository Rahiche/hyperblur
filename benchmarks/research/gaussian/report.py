"""Audit all timing/score joins and print the tables for the test notes."""

import csv
import gzip
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median

import numpy as np

from bench import CORE, S, configs, items

folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parent / "results"


def rows(name):
    path = folder / (name + ".csv")
    with path.open() if path.exists() else gzip.open(str(path) + ".gz", "rt") as f:
        yield from csv.DictReader(f)


def key(r):
    return (
        r.get("scene", r.get("name")),
        int(r["width"]),
        int(r["height"]),
        int(r["sigma"]),
    )


def scores(group):
    out = defaultdict(dict)
    for r in rows("quality_" + group):
        k = key(r)
        assert float(r["oracle_gap"]) < 1e-9
        assert r["method"] not in out[k]
        out[k][r["method"]] = r
    assert len(out) == sum(len(s) for _, _, _, s in items(group))
    for k, table in out.items():
        assert set(table) == set(configs(group)) | (
            {"imagej", "tight"} if group == "kodak" else set()
        )
        if k[1] % 8 == 0 and "stream" in table:
            assert table["stream"]["digest"] == table["precise"]["digest"]
    return out


def compare(a, b):
    x, y, z, w = [float(a[m]) - float(b[m]) for m in ("psnr", "p99", "edge", "peak")]
    clean = x >= 0 and y <= 0 and z <= 0
    return clean, clean and w <= 0, abs(x) <= 0.5 and abs(y) <= 0.25 and abs(z) <= 0.25


def quality(group, q):
    print(
        "\n",
        group,
        len(q),
        "frames",
        sum(k[1] * k[2] * 3 for k in q),
        "RGB channels, max FFT probe difference",
        max(float(m["guard"]["oracle_gap"]) for m in q.values()),
    )
    print(
        "method  median PSNR  worst peak   misses  outer misses   no_loss  with_peak  tolerance-only vs Precise"
    )
    for m in next(iter(q.values())):
        u = [mth[m] for mth in q.values()]
        ps = median(float(a["psnr"]) for a in u)
        pk = max(float(a["peak"]) for a in u)
        print(
            f"{m:12} {ps:10.6f} {pk:11.9f} {sum(int(a['miss']) for a in u):10} {sum(int(a['boundary_miss']) for a in u):8}",
            *np.sum([compare(tab[m], tab["precise"]) for tab in q.values()], axis=0),
        )
    for m in (
        ["thin", "bare"]
        + (["dual"] if group != "berkeley" else [])
        + (["imagej", "tight"] if group == "kodak" else [])
    ):
        print(
            "guard vs",
            m,
            "counts",
            *np.sum([compare(a["guard"], a[m]) for a in q.values()], axis=0),
        )
    print(
        "guard with_peak exceptions vs precise:",
        [k for k, tab in q.items() if not compare(tab["guard"], tab["precise"])[1]],
    )
    print(
        "guard RGBA max",
        max(float(tab["guard"]["rgba_peak"]) for tab in q.values()),
        "max byte difference to precise",
        max(int(tab["guard"]["worst_byte_gap"]) for tab in q.values()),
    )
    if group in ("kodak", "berkeley"):
        for s in S:
            z = [t for k, t in q.items() if k[-1] == s]
            print(
                s,
                "misses guard precise guard3",
                *[
                    sum(int(t[m]["miss"]) for t in z)
                    for m in ("guard", "precise", "guard3")
                ],
                "guard and guard3 with_peak vs precise",
                *[
                    sum(compare(t[m], t["precise"])[1] for t in z)
                    for m in ("guard", "guard3")
                ],
            )
    for m in ("guard", "guard3"):
        bad = [tab for tab in q.values() if not compare(tab[m], tab["precise"])[1]]
        if bad:
            print(
                "worst losses for",
                m,
                "(dB p99 edge peak)",
                *[
                    max(
                        0,
                        max(
                            (float(tab[m][j]) - float(tab["precise"][j])) * sign
                            for tab in bad
                        ),
                    )
                    for j, sign in zip(("psnr", "p99", "edge", "peak"), (-1, 1, 1, 1))
                ],
            )


def timings(name, q, n, boundary=None):
    t = defaultdict(lambda: defaultdict(dict))
    stats = {}
    for row in rows(name):
        if row.get("boundary") != boundary:
            continue
        k, m, i = key(row), row["method"], int(row["trial"])
        if "digest" in row:
            assert row["digest"] == q[k][m]["digest"], (name, k, m)
        assert i not in t[k][m]
        t[k][m][i] = float(row["ms"])
        counts = tuple(
            int(row[j])
            for j in ("edge_queries", "edge_direct", "edge_dense", "rechecks", "limit")
            if j in row
        )
        if "hash" in row:
            counts = (int(row["hash"]),)
        assert stats.setdefault((k, m), counts) == counts
    assert set(t) == set(q)
    out = {}
    for k, a in t.items():
        assert set(a) == (
            {"imagej", "tight"} if name == "imagej" else set(q[k]) - {"imagej", "tight"}
        )
        assert all(set(trials) == set(range(n)) for trials in a.values())
        out[k] = {m: median(v.values()) for m, v in a.items()}
    if (name.endswith("compact") or name.startswith("berkeley")) and not boundary:
        events = [stats[k, "guard"] for k in t]
        print(
            name,
            "guard totals queries direct dense rechecks capped",
            *np.sum(events, axis=0),
        )
    return out


def latency(t, group, methods, target="guard"):
    groups = defaultdict(list)
    for k, v in t.items():
        groups[group(k)].append(v)
    print(
        "group n",
        *methods,
        "ratios precise thin bare /",
        target,
        "wins vs precise thin bare",
    )
    for g, series in sorted(groups.items()):
        med = [median(a[m] for a in series) for m in methods]
        ratios = np.array(
            [[a[m] / a[target] for m in ("precise", "thin", "bare")] for a in series]
        )
        print(
            g,
            len(series),
            *[f"{v:.3f}" for v in [*med, *np.median(ratios, axis=0)]],
            *np.sum(ratios > 1, axis=0),
        )


def paired(t, n=24):
    print("sigma baseline median_paired_ratio 95% bootstrap lo hi")
    for s in S:
        keys = sorted(k for k in t if k[-1] == s)
        assert len(keys) == n
        indices = np.random.default_rng(651079).integers(0, n, (4000, n))
        for m in ("precise", "thin", "bare"):
            a = np.array([t[k][m] / t[k]["guard"] for k in keys])
            lo, hi = np.percentile(np.median(a[indices], axis=1), [2.5, 97.5])
            print(s, m, f"{np.median(a):.4f} {lo:.4f} {hi:.4f}")


def step_checks(tag=""):
    t = list(rows("quality_steps" + tag))
    assert len(t) == len(S) * 8 * len(CORE)
    print(
        "\nstep method max over sigma of mean absolute drift %, max drift %, worst comb sigma64"
    )
    for m in CORE:
        d = [
            [
                100 * abs(float(r[j]) / s - 1)
                for r in t
                if r["method"] == m and int(r["sigma"]) == s
                for j in ("x", "y")
            ]
            for s in S
        ]
        assert np.shape(d) == (5, 16)
        print(
            m,
            f"{np.mean(d, 1).max():.5f}",
            f"{np.max(d):.5f}",
            max(
                float(r[j])
                for r in t
                if r["method"] == m and r["sigma"] == "64"
                for j in ("comb_x_peak", "comb_y_peak")
            ),
        )
    e = list(rows("envelope" + tag))
    assert [int(r["sigma"]) for r in e] == list(range(16, 97, 16))
    print(
        "envelope, max ideal bound",
        max(float(r["ideal_bound"]) for r in e),
        "guard adverse failures",
        sum(abs(int(r["guard"]) - float(r["ref"])) > 0.500000001 for r in e),
    )


def deeper():
    base = {}
    label = {}
    for g in ("kodak", "extra", "rotate", "stress"):
        for k, table in scores(g).items():
            assert k not in base
            base[k] = table
            label[k] = g
    q = defaultdict(dict)
    for r in rows("quality_deep"):
        k, m = key(r), r["method"]
        assert m not in q[k]
        if m in base[k]:
            assert r["digest"] == base[k][m]["digest"]
            # Noise and border used a four-channel FFT in the original
            # stress pass and a three-channel FFT in the deep pass.
            tol = 1e-12 if k[0] in ("noise", "border") else 0
            assert all(
                abs(float(r[i]) - float(base[k][m][i])) <= tol
                for i in ("miss", "peak", "psnr", "p99", "edge")
            )
        q[k][m] = r
    assert set(q) == {k for k in base if k[-1] >= 64}
    methods = ("precise", "thin", "bare", "guard", "deepDual", "deep", "deep3")
    assert all(set(t) == set(methods) for t in q.values())
    print("\nStride 16 challenge at sigma >=64")
    for group in ("kodak", "extra", "rotate", "stress"):
        z = {k: v for k, v in q.items() if label[k] == group}
        print(group, len(z), "cases")
        for m in methods:
            bad = [k for k, t in z.items() if not compare(t[m], t["precise"])[1]]
            print(
                m,
                "misses, max peak, with_peak vs Precise",
                sum(int(t[m]["miss"]) for t in z.values()),
                max(float(t[m]["peak"]) for t in z.values()),
                len(z) - len(bad),
            )
            if m in ("deep", "deep3") and bad:
                print("failed cases", bad)
    for name in ("deep_3565", "deep_8123"):
        t = timings(name, q, 7)
        print(name, "median ms by size. Kodak orientations pooled. Excludes stress.")
        for k in sorted(t):
            if k[0] in ("half", "checker"):
                print(
                    k,
                    "ms precise thin deep",
                    *[round(t[k][m], 4) for m in ("precise", "thin", "deep")],
                )
        latency(
            {k: a for k, a in t.items() if label[k] != "stress"},
            lambda k: (max(k[1:3]), k[3]),
            methods,
            "deep",
        )
    all_rot = {k: v.copy() for k, v in base.items() if label[k] == "rotate"}
    for k, v in all_rot.items():
        if k[-1] >= 64:
            for m, m2 in [("guard", "deep"), ("guard3", "deep3"), ("dual", "deepDual")]:
                v[m] = q[k][m2]
    for session in ("rotating_deep", "rotating_repeat"):
        for b in ("reuse", "once"):
            t = timings(session, all_rot, 3, b)
            print(session, b, "DEEP build, ms")
            latency(t, lambda k: (k[1], k[3]), CORE)

    sensitivity(base, q)


def sensitivity(base, q):
    data = defaultdict(lambda: defaultdict(dict))
    for r in rows("sensitivity"):
        k, m, cut = key(r), r["method"], int(r["cut"])
        assert float(r["oracle_gap"]) < 1e-9
        assert m not in data[cut][k]
        expected = base[k][m]
        if k[-1] >= 64 and m in ("guard", "guard3"):
            expected = q[k][{"guard": "deep", "guard3": "deep3"}[m]]
        assert r["digest"] == expected["digest"]
        if cut == 5:
            assert all(
                r[i] == expected[i] for i in ("peak", "miss", "psnr", "edge", "p99")
            )
        data[cut][k][m] = r
    assert sorted(data) == [3, 4, 5, 8]
    print(
        "Kodak reference sensitivity, DEEP guard, truncation in sigma, median PSNR, largest error, misses, with_peak vs Precise"
    )
    for cut, records in sorted(data.items()):
        assert len(records) == 120
        for m in ("guard", "guard3", "precise", "default"):
            v = [r[m] for r in records.values()]
            print(
                cut,
                m,
                round(median(float(u["psnr"]) for u in v), 8),
                round(max(float(u["peak"]) for u in v), 9),
                sum(int(u["miss"]) for u in v),
                sum(compare(u[m], u["precise"])[1] for u in records.values()),
            )
    for m in ("imagej", "tight", "thin", "bare", "precise"):
        print(
            "DEEP Kodak guard with_peak vs",
            m,
            sum(compare(a["guard"], base[k][m])[1] for k, a in data[5].items()),
        )
    for s in (64, 96):
        for m in ("precise", "thin", "deepDual", "deep", "deep3"):
            entries = [t for k, t in q.items() if k[1] == 3840 and k[3] == s]
            print(
                "4K",
                s,
                m,
                "count, misses, max peak, with_peak vs precise",
                len(entries),
                sum(int(t[m]["miss"]) for t in entries),
                max(float(t[m]["peak"]) for t in entries),
                sum(compare(t[m], t["precise"])[1] for t in entries),
            )
    for group in ("kodak", "extra", "rotate", "stress"):
        full = scores(group)
        for name, dname in (("guard", "deep"), ("guard3", "deep3")):
            pairs = [
                (q[k]["precise"], q[k][dname])
                if k[-1] >= 64
                else (t["precise"], t[name])
                for k, t in full.items()
            ]
            print(
                group,
                "DEEP",
                name,
                "over all strengths, with_peak vs precise, miss guard and precise, max error and outer misses",
                sum(compare(a, b)[1] for b, a in pairs),
                sum(int(a["miss"]) for _, a in pairs),
                sum(int(b["miss"]) for b, _ in pairs),
                max(float(a["peak"]) for _, a in pairs),
                sum(int(a["boundary_miss"]) for _, a in pairs),
            )


def report():
    sets = {
        "kodak": [("kodak_4799", 9), ("kodak_8807", 7), ("kodak_compact", 7)],
        "extra": [("extra_1359", 9), ("extra_3829", 7), ("extra_compact", 7)],
        "control": [("control", 7), ("control_compact", 7)],
        "stress": [("stress_2115", 5), ("stress_compact", 5)],
    }
    by = {
        "kodak": lambda k: k[-1],
        "extra": lambda k: (k[1], k[-1]),
        "control": lambda k: k[-1],
        "stress": lambda k: (k[0], k[-1]),
    }
    for g, sessions in sets.items():
        q = scores(g)
        quality(g, q)
        if g == "kodak":
            ij = timings("imagej", q, 5)
        for name, n in sessions:
            t = timings(name, q, n)
            print("\n", name, "ms, median of case medians")
            if g == "kodak":
                for k, a in t.items():
                    a.update(ij[k])
            latency(t, by[g], list(next(iter(q.values()))))
            if g == "kodak":
                paired(t)
            if g == "control":
                for a, b in [
                    ("normalEdge", "dual"),
                    ("scalarTest", "guard3"),
                    ("guard", "dual"),
                ]:
                    print(
                        a,
                        "/",
                        b,
                        "median paired ratio",
                        round(median(v[a] / v[b] for v in t.values()), 4),
                        "identical outputs",
                        sum(u[a]["digest"] == u[b]["digest"] for u in q.values()),
                    )
    q = scores("rotate")
    quality("rotate", q)
    for name in ("rotating_indexed", "rotating_compact"):
        for boundary in ("reuse", "once"):
            t = timings(name, q, 3, boundary)
            print("\n", name, boundary, "ms, median of case medians")
            latency(t, by["extra"], CORE)
    step_checks()
    deeper()
    step_checks("_deep")
    q = scores("berkeley")
    quality("berkeley", q)
    assert len(q) == 1000
    challenges = defaultdict(list)
    for r in rows("disputes"):
        challenges[r["scene"], int(r["sigma"])].append(r)
    closest = [0, 0]
    for (scene, w, h, s), table in q.items():
        a = challenges[scene, s]
        assert len(a) == int(table["guard"]["diff_precise"])
        miss_guard = sum(
            abs(float(r["reference"]) - int(r["guard"])) > 0.500000001 for r in a
        )
        miss_precise = sum(
            abs(float(r["reference"]) - int(r["precise"])) > 0.500000001 for r in a
        )
        assert miss_guard - miss_precise == int(table["guard"]["miss"]) - int(
            table["precise"]["miss"]
        )
        assert miss_guard + miss_precise == len(a)
        closest[0] += miss_precise
        closest[1] += miss_guard
    print(
        "Berkeley direct recalculation, differing decisions, guard closer, Precise closer",
        sum(closest),
        *closest,
    )
    for name in ["berkeley_4907", "berkeley_52923"]:
        t = timings(name, q, 7)
        print(name, "DEEP build, ms, median of case medians")
        latency(t, by["kodak"], configs("berkeley"))
        paired(t, 200)
    print(
        "PASS timing counts, method sets, repeated counters/hashes and all native score digest joins"
    )


if __name__ == "__main__":
    report()
