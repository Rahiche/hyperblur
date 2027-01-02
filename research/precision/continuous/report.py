"""Check recorded native timing and quality probes. Print medians in microseconds."""

import csv
import math
from collections import defaultdict
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1] / "results/scale"
NAMES = ["fit4", "log4", "fit5", "log5", "fit7", "log7", "even8", "log9", "log12"]
STAGES = [(0, 0), (0, 1), (0, 2), (1, 1), (1, 2)]


def read(path):
    quality = {}
    times = {}
    with path.open() as stream:
        for row in csv.reader(stream):
            mode, name, d, stage, x, y = row
            assert name in NAMES and d in ("0", "1")
            if mode == "Q":
                key = (name, int(d), int(stage))
                assert key not in quality
                assert 0 < float(x) <= float(y) < 6
                quality[key] = (float(x), float(y))
            else:
                assert mode == "T"
                key = (name, int(d), int(stage), int(x))
                assert key not in times and math.isfinite(float(y)) and float(y) > 0
                times[key] = 1000 * float(y)
    assert (
        len(times) == len(NAMES) * len(STAGES) * 11 and len(quality) == len(NAMES) * 8
    )
    table = {}
    for name in NAMES:
        probes = [quality[name, d, p] for d in range(2) for p in range(4)]
        table[name] = [sum(x for x, _ in probes) / 8, max(y for _, y in probes)] + [
            median(times[name, d, s, r] for r in range(11)) for d, s in STAGES
        ]
    return table


def report(device):
    trials = defaultdict(list)
    for index in range(1, 4):
        for name, values in read(ROOT / f"{device}-{index}.csv").items():
            trials[name].append(values)
    print(
        device,
        "mean | peak | filters | sparse prep | sparse full | dense prep | dense full",
    )
    for name, rows in trials.items():
        center = [(max if i == 1 else median)(col) for i, col in enumerate(zip(*rows))]
        print(name, *[f"{v:.4f}" for v in center])
    for a, b in [("fit4", "log5"), ("fit5", "log7"), ("fit7", "log9")]:
        for i in (2, 4, 6):
            diffs = [100 * (1 - x[i] / y[i]) for x, y in zip(trials[a], trials[b])]
            print(
                f"{a} vs {b} {['filters', 'sparse full', 'dense full'][i // 2 - 1]} reduction %",
                *(f"{v:.2f}" for v in diffs),
            )


if __name__ == "__main__":
    for device in ["m3", "l4"]:
        report(device)
