"""Validate all matched blocks and print summaries using only the raw CSVs."""

import csv
import math
import statistics as st
import sys
from collections import defaultdict

from study import OUT, SEEDS, SIZES


def load(path):
    with path.open() as f:
        return list(csv.DictReader(f))


def p95(x):
    return sorted(x)[math.ceil(0.95 * len(x)) - 1]


def med(rows, key="gpu_us"):
    return st.median(float(r[key]) for r in rows)


def table(mode, w, s, seeds):
    groups = defaultdict(list)
    by_scene = defaultdict(list)
    for seed in seeds:
        by_method = defaultdict(list)
        matched = defaultdict(list)
        rows = load(OUT / f"{mode}-{w}-{s}-{seed}.csv")
        for r in rows:
            if int(r["frame"]) < 0:
                continue
            assert int(r["seed"]) == seed and int(r["w"]) == w and int(r["sigma"]) == s
            assert 0 < float(r["gpu_us"]) and 0 < float(r["wall_us"])
            by_method[r["method"]].append(r)
            if int(r["slot"]) >= 0:
                matched[int(r["frame"])].append(r)
                by_scene[r["scene"], r["method"], seed].append(r)
        n = (96 if mode == "time" else 48) if (w, s) == (3840, 64) else 60
        assert sorted(matched) == list(range(n))
        expected = set(by_method) - {"upload", "download", "download_rt"}
        for block in matched.values():
            assert len(block) == len(expected) and {r["method"] for r in block} == expected
            assert sorted(int(r["slot"]) for r in block) == list(range(len(block)))
            assert len({r["scene"] for r in block}) == 1
        for m, items in by_method.items():
            groups[m].append(items)
    assert all(len(v) == 3 for v in groups.values())
    print(mode, w, s, "frame count per method per launch", n)
    print(
        "method             GPU by launch (us)       GPU    p95   encode     wall   prep   thermalMax"
    )

    def gpu(m):
        return st.median(med(x) for x in groups[m])

    for m in sorted(groups, key=gpu):
        v = groups[m]
        timing = [med(x) for x in v]
        pct = st.median(p95([float(r["gpu_us"]) for r in x]) for x in v)
        enc, wall, prep = [
            st.median(med(x, k) for x in v) for k in ["encode_us", "wall_us", "prepare_us"]
        ]
        heat = max(int(r["thermal"]) for x in v for r in x)
        print(
            f"{m:18} {timing[0]:6.1f} {timing[1]:6.1f} {timing[2]:6.1f} {gpu(m):8.1f} "
            f"{pct:6.1f} {enc:8.1f} {wall:8.1f} {prep:6.1f} {heat}"
        )
    for m in [
        "splat32_rt",
        "splatTwo_rt",
        "splatQuad_rt",
        "splat16Two_rt",
        "splat16Three_rt",
        "splatTwo",
    ]:
        if m not in groups:
            continue
        for other in ["mps", "live_rt", "weighted_rt", "dense_rt", "t4_rt"]:
            if other not in groups:
                continue
            winners = []
            for x, y in zip(groups[m], groups[other]):
                assert [int(r["frame"]) for r in x] == list(range(n))
                winners.append(sum(med(x[i : i + 6]) < med(y[i : i + 6]) for i in range(0, n, 6)))
            print(
                f"{m} vs {other} ratio of GPU medians {gpu(other) / gpu(m):.3f}x, "
                f"six-sample block wins {winners} / {n // 6}"
            )
    if mode == "time" and (w, s) == (3840, 64) and "weighted_rt" in groups:
        keys = ["mps", "live_rt", "weighted_rt", "splat32_rt", "splatTwo_rt", "splatQuad_rt"]
        print("scene", *keys)
        for scene in sorted({k[0] for k in by_scene}):
            print(
                scene,
                *[
                    round(st.median(med(by_scene[scene, m, seed]) for seed in seeds), 1)
                    for m in keys
                ],
            )
    print()


def quality(path):
    rows = load(path)
    assert rows
    groups = defaultdict(list)
    for r in rows:
        groups[r["method"]].append(r)
    assert len(set(map(len, groups.values()))) == 1
    print(path.name, "n per method", len(next(iter(groups.values()))))
    if "psnr" in rows[0]:
        keys = "min:psnr mean:err_rms max:err_rms max:peak max:border_rms max:border_peak max:inner_peak"
    elif "strength10_90" in rows[0]:
        keys = "min:strength10_90 max:strength10_90 abs:center_shift max:step_peak max:line_peak max:edge_peak"
    else:
        keys = "max:rms max:peak max:delta_rms max:delta_peak max:block_delta_peak"
        if "block_delta_rms" in rows[0]:
            keys += " max:block_delta_rms"
    print("method", keys)
    for m, v in groups.items():
        line = []
        for spec in keys.split():
            op, k = spec.split(":")
            a = [float(r[k]) for r in v]
            line.append(
                {"min": min, "max": max, "mean": st.mean, "abs": lambda a: max(map(abs, a))}[op](a)
            )
        print(f"{m:18}", " ".join(f"{x:8.4f}" for x in line))
    print()


if __name__ == "__main__":
    if "extra" in sys.argv:
        for s in [32, 64]:
            table("time", 3840, s, [433, 667, 1009])
    elif "fine" in sys.argv:
        table("time", 3840, 32, [851, 1471, 2077])
    else:
        for w, h, s in SIZES:
            table("time", w, s, SEEDS)
        table("batch", 3840, 64, SEEDS)
    if "time" not in sys.argv:
        for p in sorted(OUT.glob("*.csv")):
            if not p.name.startswith(("batch-", "time-")):
                quality(p)
