"""Check the 4K sparse runs and per-shift diagnostics with the standard library."""

import csv
import math
from collections import defaultdict
from statistics import median
from report import ROOT

NAMES = ["spectral", "dense", "shuffled", "eight", "reverse", "minimax"]
SCENES = [
    "alpine_golden",
    "tokyo_neon",
    "gradient",
    "cards",
    "text",
    "comb",
    "diagonal",
    "checks",
    "grid",
] + [f"{m}_mask" for m in NAMES if m != "dense"]


def timing(study):
    methods = NAMES if study == "minimax" else NAMES[:-1]
    stages = 3 if study == "sparse" else 4
    sessions = defaultdict(list)
    for k in range(1, 4):
        times, probes, strips = {}, {}, set()
        with (ROOT / f"m3-{study}-{k}.csv").open() as src:
            for kind, bank, index, s, x, y in csv.reader(src):
                m, s, x0 = methods[int(index)], int(s), float(x)
                assert int(index) >= 0 and bank == "fit5"
                if kind == "Q":
                    assert 0 < x0 <= float(y) < 6 and (m, s) not in probes
                    probes[m, s] = float(y)
                elif kind == "S":
                    key = (m, s, int(x))
                    assert stages == 4 and int(y) == 3840 * 270 and key not in strips
                    strips.add(key)
                else:
                    key = (m, s, int(x))
                    assert kind == "T" and key not in times and 0 < float(y) < 1000
                    times[key] = float(y)
        assert set(probes) == {(m, p) for m in methods for p in range(4)}
        assert strips == (
            {(m, p, s) for m in methods for p in range(4) for s in [3, 4]}
            if stages == 4
            else set()
        )
        assert len(times) == len(methods) * stages * 11
        for m in methods:
            sessions[m].append(
                [
                    median(times[m, s, i] for i in range(11))
                    for s in range(1, stages + 1)
                ]
            )
    print(
        study, "GPU ms: preparation / full / strip / restricted strip (where available)"
    )
    for m, rows in sessions.items():
        print(m, *(f"{median(col):.6f}" for col in zip(*rows)))
        if stages == 4:
            print(
                "  savings vs same sampler, unrestricted prep %",
                *[round(100 * (1 - r[3] / r[2]), 1) for r in rows],
            )


def motion():
    data = {}
    with (ROOT / "sparse-motion.csv").open() as src:
        for r in csv.DictReader(src):
            k = (r["scene"], int(r["sigma"]), r["method"], int(r["shift"]))
            assert k not in data
            d = [
                float(r[field]) if r[field] else None
                for field in ("rms", "peak", "delta_rms", "delta_peak", "mean")
            ]
            assert 0 <= d[0] <= d[1] <= 255 and 0 <= d[-1] <= 255
            if k[-1] == 0:
                assert d[2:4] == [None, None]
            else:
                assert 0 <= d[2] <= d[3] <= 510
            if k[2] == "dense":
                assert d[0] == 0 and d[2] in (None, 0)
            data[k] = d
    assert len(data) == len(SCENES) * 2 * len(NAMES) * 32
    for sigma in (48, 104):
        print("σ", sigma, "RMS / peak / RMS change / peak change / mean range")
        for scene in SCENES:
            for m in NAMES:
                rows = [data[scene, sigma, m, i] for i in range(32)]
                rms, peak, delta, change, mean = zip(*rows)
                if scene == m + "_mask":
                    # The wider filter reaches edge-clamped guard pixels.
                    assert max(mean) > (254 if sigma == 48 else 252) and min(mean) < 3
                if scene == "comb" and m != "eight":
                    assert max(peak) == 0
                if m == "dense":
                    continue

                def norm(seq):
                    return math.sqrt(sum(x * x for x in seq) / len(seq))

                print(
                    scene,
                    m,
                    *[
                        round(x, 4)
                        for x in (
                            norm(rms),
                            max(peak),
                            norm(delta[1:]),
                            max(change[1:]),
                            min(mean),
                            max(mean),
                        )
                    ],
                )


if __name__ == "__main__":
    for name in ("sparse", "window", "minimax"):
        timing(name)
    motion()
