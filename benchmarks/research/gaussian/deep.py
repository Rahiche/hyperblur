"""Challenge the stride eight plateau with a stride sixteen cascade."""

import csv
import random
import sys
from hashlib import sha256
from pathlib import Path
from time import perf_counter_ns as now

import numpy as np

from bench import Runner, items, load
from quality import metrics, oracle


def cases():
    for g in ["kodak", "extra", "stress", "rotate"]:
        for name, w, h, strengths in items(g):
            for s in strengths:
                if s >= 64:
                    yield name, w, h, s


def run(d, seed, mode):
    names = list(cases())
    rng = random.Random(seed)
    rng.shuffle(names)
    methods = ["guard", "precise", "thin", "bare", "deep", "deep3", "deepDual"]
    r = Runner(d)
    r2 = Runner(d / "deep")
    z = csv.writer(sys.stdout, lineterminator="\n")
    fields = ["scene", "width", "height", "sigma", "method", "digest"]
    if mode == "quality":
        z.writerow(
            fields + ["psnr", "rmse", "edge", "peak", "miss", "boundary_miss", "p99"]
        )
    else:
        z.writerow(fields + ["seed", "trial", "order", "ms", "rechecks", "limit"])
    for scene, w, h, s in names:
        x = load(d, scene, w, h)
        h, w = x.shape[:2]
        y = np.empty_like(x)
        jobs = {}
        rng.shuffle(methods)
        for m in methods:
            if m.startswith("deep"):
                jobs[m] = r2.bind(
                    {"deep": "guard", "deep3": "guard3", "deepDual": "dual"}[m], s, x, y
                )
            else:
                jobs[m] = r.bind(m, s, x, y)
        snap = {}
        if mode == "quality":
            ref = oracle(x[:, :, :3], s)
            opaque = bool(np.all(x[:, :, 3] == 255))
        for trial in [-2] if mode == "quality" else range(-2, 7):
            rng.shuffle(methods)
            for order, m in enumerate(methods):
                func, args, _ = jobs[m]
                tic = now()
                code = func(*args)
                ms = (now() - tic) * 1e-6
                if code:
                    raise RuntimeError
                if trial in (-2, 6):
                    digest = sha256(y).hexdigest()[:24]
                    assert snap.setdefault(m, digest) == digest
                base = [scene, w, h, s, m, snap[m]]
                if mode == "quality":
                    if opaque:
                        assert np.all(y[:, :, 3] == 255)
                    z.writerow(base + metrics(y[:, :, :3], ref))
                elif trial >= 0:
                    counters = np.zeros(5, np.int32)
                    if m != "precise":
                        (r2 if m.startswith("deep") else r).stats(
                            args[0], counters.ctypes.data
                        )
                    z.writerow(base + [seed, trial, order, round(ms, 6), *counters[3:]])
                    _ = int(y[rng.randrange(h), rng.randrange(w), 0])
        for _, args, drop in jobs.values():
            drop(args[0])
        sys.stdout.flush()


if __name__ == "__main__":
    run(Path(sys.argv[1]), int(sys.argv[2]), sys.argv[3])
