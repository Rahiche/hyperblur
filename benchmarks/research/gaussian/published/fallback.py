"""A work cap can be a dispatch signal rather than permission to skip corrections."""

import csv
import random
import sys
from hashlib import sha256
from pathlib import Path
from time import perf_counter_ns

import numpy as np

from compare_cpu import radii
from protocol import All, get, inputs


def dispatch(apps, s, x, y):
    last, second, _, _, limit = apps.run("lsStrip", s, x, y)
    w, h = x.shape[:2]
    redo = bool(limit or last >= w * h // 8192 + 30 or second >= w * h // 2048 + 120)
    if redo:
        apps.run("fftd11", s, x, y)
    return redo


def measure(d, seed):
    rng = random.Random(seed)
    apps = All(d)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(["group", "scene", "method", "trial", "ms", "redo", "sha"])
    radii(64)
    for group in ("main", "stress"):
        names, w, h, s = next(inputs(group))
        methods = (
            ("fallback", "dct9", "tier3") if group == "main" else ("fallback", "fftd11")
        )
        imgs = {n: get(d, n, w, h) for n in names}
        y = np.empty_like(imgs[names[0]])
        jobs = [(n, m) for m in methods for n in names]
        expected = {}
        for i in range(-2, 3):
            rng.shuffle(jobs)
            for n, m in jobs:
                x = imgs[n]
                before = perf_counter_ns()
                if m == "fallback":
                    redo = dispatch(apps, s, x, y)
                else:
                    apps.run(m, s, x, y)
                    redo = False
                ms = (perf_counter_ns() - before) * 1e-6
                _ = int(y[0, i, 0])
                if i in (-2, 2):
                    digest = sha256(y).hexdigest()
                    assert expected.setdefault((n, m), digest) == digest
                if i >= 0:
                    z.writerow([group, n, m, i, ms, int(redo), expected[n, m]])
            sys.stdout.flush()


if __name__ == "__main__":
    measure(Path(sys.argv[1]), int(sys.argv[2]))
