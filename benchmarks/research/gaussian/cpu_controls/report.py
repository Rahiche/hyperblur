"""Recompute times, consistency and diagnostics from CSV. Ratios >1 favor HB."""

import csv
import itertools
from pathlib import Path

import numpy as np


def read(name):
    with (Path("results") / (name + ".csv")).open() as f:
        return list(csv.DictReader(f))


methods = [0, 32, 54, 100, 132, 154, 200, 201]


def stats():
    outputs = {}
    rng = np.array(list(itertools.product(range(6), repeat=6)), int)
    for key, seeds, labels, timed in [
        ("test", [24257, 190763], methods[:6], 12),
        ("direct", [33247, 73819], [0, 100, 200, 201], 10),
    ]:
        for n in [4, 1]:
            obs = []
            for seed in seeds:
                rows = read(f"{key}_{seed}_{n}")
                expected = 2 * len(labels) * 6 * (timed + 2)
                assert len(rows) == expected
                assert (
                    len({(r["scene"], r["sigma"], r["method"], r["rep"]) for r in rows})
                    == expected
                )
                for r in rows:
                    k = tuple(r[i] for i in ["scene", "sigma", "method", "rep"])
                    assert outputs.setdefault(k, r["digest"]) == r["digest"], k
                obs.append([r for r in rows if int(r["rep"]) >= 0])
            for s in [64, 32]:
                names = sorted({r["scene"] for r in rows})
                print(
                    key,
                    "tasks",
                    n,
                    "sigma",
                    s,
                    "mode p50/p95*2 ms, paired geometric ratio [scene-resampled interval] min/max per scene-run",
                )
                med = {}
                for mode in labels:
                    a = np.array(
                        [
                            [
                                [
                                    float(r["ms"])
                                    for r in table
                                    if r["scene"] == name
                                    and int(r["method"]) == mode
                                    and int(r["sigma"]) == s
                                ]
                                for name in names
                            ]
                            for table in obs
                        ]
                    )
                    assert a.shape == (2, 6, timed) and np.all(a > 0)
                    med[mode] = np.median(a, axis=2)
                    ref = 0 if mode < 100 or mode == 200 else 100
                    ratio = med[mode] / med[ref]
                    cluster = np.log(ratio).mean(axis=0)
                    lo, hi = np.percentile(
                        np.exp(cluster[rng].mean(axis=1)), [2.5, 97.5]
                    )
                    print(
                        f"{mode:3}",
                        *np.round(np.percentile(a, [50, 95], axis=(1, 2)).T.ravel(), 4),
                        *[
                            f"{v:.4f}"
                            for v in [
                                np.exp(cluster.mean()),
                                lo,
                                hi,
                                ratio.min(),
                                ratio.max(),
                            ]
                        ],
                    )
    print("Verified unique outputs across runs and task counts:", len(outputs))
    check = read("pilot")
    d = {}
    for r in check:
        key = (r["scene"], r["sigma"], r["rep"], r["method"])
        d[key] = r["digest"]
    assert all(d[(*k[:3], "0")] == v for k, v in d.items() if k[3] == "35")
    print("Verified pilot mode 35 vs 0, all paired digests")


def quality():
    static = read("photos") + read("direct_photos")
    pans = read("pans") + read("direct_pans")
    width = read("width") + read("direct_width")
    pattern = read("final_patterns") + read("direct_patterns")
    step = read("final_steps") + read("direct_steps")
    wit = read("all_witness")
    for mode in methods:

        def get(db, field, s=None, scene=None):
            vals = [
                float(r[field])
                for r in db
                if int(r["method"]) == mode
                and (s is None or int(r["sigma"]) == s)
                and (scene is None or r["scene"] == scene)
            ]
            assert len(vals) > 0
            return np.array(vals)

        for a, rows in [
            (static, 18),
            (pans, 192),
            (width, 82),
            (pattern, 816),
            (step, 128),
            (wit, 48),
        ]:
            assert sum(int(r["method"]) == mode for r in a) == rows, (mode, rows)
        print(
            "mode",
            mode,
            "mean full RMS at sigma 32 64 96 and max full peak",
            *[round(float(get(static, "full_rms", s).mean()), 6) for s in [32, 64, 96]],
            get(static, "full_peak").max(),
        )
        print(
            "peak motion pans library rail london, changing width, stripe32/64/96",
            *np.round(
                [
                    *[
                        get(pans, "motion_peak", scene=p).max()
                        for p in ["library", "rail", "london"]
                    ],
                    get(width, "motion_peak").max(),
                    *[get(pattern, "motion_peak", s).max() for s in [32, 64, 96]],
                ],
                5,
            ),
        )
        print(
            "step min/max sigma",
            *np.round(
                [
                    f(get(step, "sigma_est", s))
                    for s in [32, 40, 64, 96]
                    for f in [min, max]
                ],
                4,
            ),
        )
        print(
            "worst linear interior 8x8 at 32/64/96",
            *np.round(
                [
                    float(r["bound"])
                    for r in wit
                    if int(r["method"]) == int(r["adversary"]) == mode
                    and r["block"] == "8"
                ],
                5,
            ),
        )
        print(
            "actual byte motion max on all 8x8 witnesses",
            *[
                max(
                    abs(float(r["actual"]))
                    for r in wit
                    if int(r["method"]) == mode
                    and r["block"] == "8"
                    and int(r["sigma"]) == s
                )
                for s in [32, 64, 96]
            ],
        )


if __name__ == "__main__":
    stats()
    quality()
