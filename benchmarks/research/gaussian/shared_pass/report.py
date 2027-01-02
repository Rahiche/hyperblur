"""Check reference joins, count errors just once per scene, compare paired medians."""

import csv
from pathlib import Path
from statistics import median as med

import numpy as np


def rows(name):
    return list(
        csv.DictReader((Path("results") / (name + ".csv")).read_text().splitlines())
    )


gold = {
    a["case"]: a["reference"]
    for a in csv.DictReader(
        Path("../authors/results/quality.csv").read_text().splitlines()
    )
    if a["group"] in ("main", "hard") and a["mode"] == "55"
}
gold.update({a["scene"]: a["reference"] for a in rows("ref") + rows("extra")})


def shots(data, n):
    methods = {}
    for a in data:
        label, key = a["method"], a["scene"]
        if int(a["trial"]) >= 0:
            methods.setdefault(label, {}).setdefault(key, []).append(a)
        assert (a["sha"] == gold[key]) == (int(a["diff"]) == 0), a
    print(
        "method               n   median    p95     max    wrong   rerun    first    second     third     full"
    )
    m = {}
    for label, points in sorted(methods.items()):
        m[label] = {}
        durations = []
        single = []
        for key, visits in points.items():
            assert len(visits) == n and len({a["sha"] for a in visits}) == 1
            assert {int(a["trial"]) for a in visits} == set(range(n))
            single.append(visits[0])
            ms = [float(a["total_ms"]) for a in visits]
            m[label][key] = med(ms)
            durations += ms
        total = lambda k, single=single: sum(int(a[k]) for a in single)
        print(
            f"{label:<20}{len(points):2d} {med(m[label].values()):8.3f} {np.percentile(durations, 95):7.2f} {max(durations):7.2f} {total('diff'):8d} {sum(int(a['enhanced']) < 0 for a in single):7d}",
            *(f"{total(k):9d}" for k in ["first", "second", "third", "full"]),
        )
    for p in ["", "p12_", "z12_"]:
        for base, ref in [
            ("hb", "hbDot"),
            ("hb", "same7"),
            ("hb", "same8"),
            ("hb", "grid110"),
            ("grid110", "gridDot110"),
            ("same7", "plain7"),
        ]:
            base = p + base
            ref = p + ref
            if base not in m or ref not in m:
                continue
            ratio = [m[ref][k] / v for k, v in m[base].items()]
            print(
                f"{ref} / {base}    {med(ratio):.4f}x   [{min(ratio):.4f}, {max(ratio):.4f}]  {sum(t > 1 for t in ratio)}/{len(ratio)}"
            )
    return m


for lib in ["sc9", "ass"]:
    data = rows(lib)
    print("\n", lib)
    shots(data, 3)
    for method in ["same", "cap", "lift"]:
        print(
            method,
            "front, repair, rerun medians",
            *[
                round(
                    med(
                        [
                            med(
                                [
                                    float(a[k])
                                    for a in data
                                    if a["scene"] == s
                                    and a["method"] == method
                                    and int(a["trial"]) >= 0
                                ]
                            )
                            for s in sorted({a["scene"] for a in data})
                        ]
                    ),
                    3,
                )
                for k in ["front_ms", "post_ms", "fallback_ms"]
            ],
        )
    c = [a for a in rows("coverage") if a["mode"] == lib]
    print(
        "before",
        sum(int(a["wrong"]) for a in c),
        "outside",
        sum(int(a["outside_max"]) for a in c),
    )
for prefix, seeds, sets in [
    ("", [713219, 309917], ["main", "fresh"]),
    ("end_", [178349, 500251], ["main", "fresh", "extra"]),
    ("retest_", [32911, 828811], ["main", "fresh", "extra"]),
]:
    count = 3 if prefix == "retest_" else 4
    saved = {}
    for seed in seeds:

        def table(group, prefix=prefix, seed=seed, saved=saved):
            data = rows(f"{prefix}{group}_{seed}")
            for a in data:
                code = a["scene"], a["method"]
                assert saved.setdefault(code, a["sha"]) == a["sha"]
            return data

        pool = []
        for group in sets:
            data = table(group)
            pool += data
            print(f"\n{seed} {group}")
            shots(data, count)
        print(f"\n{seed} pooled 4K")
        m = shots(pool, count)
        print("scene medians in ms")
        print("scene", *sorted(m))
        for key in sorted(m[next(iter(m))]):
            print(key, *(round(m[k][key], 3) for k in sorted(m)))
        for group in ["small", "hard"]:
            data = table(group)
            for s in [32, 96] if group == "small" else [0]:
                print(f"\n{seed} {group} sigma={s or 'mixed'}")
                shots([a for a in data if not s or int(a["sigma"]) == s], count)
for name in [
    "three",
    "holes",
    "guard_three",
    "guard_periodic",
    "guard_comb",
    "guard_slant",
    "profile_three",
    "profile_holes",
    "profile_slant",
    "end_three_356821",
    "end_holes_23131",
    "end_holes_813421",
    "end_slant_165211",
    "end_comb_76461",
]:
    data = rows(name)
    print("\n" + name, "wrong / probes")
    for method in sorted({a["method"] for a in data}):
        g = [a for a in data if a["method"] == method]
        print(
            method,
            sum(int(a["wrong"]) for a in g),
            "/",
            len(g),
            "fallback",
            sum(int(a["enhanced"]) < 0 for a in g),
        )
for name in [
    "tune",
    "gridsearch",
    "low_main",
    "low_hard",
    "guard_main",
    "guard_hard",
    "profile_main",
]:
    data = [a for a in rows(name) if int(a["trial"]) == -1]
    print("\n" + name, "differing bytes only")
    for m in sorted({a["method"] for a in data}):
        print(m, sum(int(a["diff"]) for a in data if a["method"] == m))
if Path("results/audit.csv").is_file():
    data = rows("audit")
    for group in ["gap", "bsds", "hd"]:
        print("\nfull audit", group)
        for m in sorted({a["method"] for a in data}):
            g = [
                a
                for a in data
                if a["method"] == m
                and (
                    "bsds"
                    if a["scene"].startswith(("val", "train"))
                    else "hd"
                    if a["scene"] in ["library", "duck"]
                    else "gap"
                )
                == group
            ]
            assert all((int(a["diff"]) == 0) == (a["sha"] == a["reference"]) for a in g)
            print(
                m,
                len(g),
                sum(int(a["diff"]) for a in g),
                sum(int(a["enhanced"]) < 0 for a in g),
            )
if Path("results/tail.csv").is_file():
    data = rows("tail")
    print("\ntails  scene method median_ms fallback diff misses")
    for name, m in sorted({(a["scene"], a["method"]) for a in data}):
        g = [
            a
            for a in data
            if a["scene"] == name and a["method"] == m and int(a["trial"]) >= 0
        ]
        a = g[0]
        print(
            name,
            m,
            round(med(float(t["total_ms"]) for t in g), 3),
            a["fallback"],
            a["diff"],
            a["misses"],
        )
