"""Near ties, with the full automatic FFT rescue. Opaque sources throughout."""

import csv
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import bench
import numpy as np
from compare_cpu import radii
from quality import oracle

from match import Library


def tails(t, b, r, seed):
    engine = Library(t, b, r / "upgrade")
    methods = ["base_hb", "p12_hb", "z12_hb", "p12_same7", "p12_grid110", "fft"]
    names = ["half", "checker", "noise", "border"]
    rng = random.Random(seed)
    rad = radii(64)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        [
            "scene",
            "method",
            "trial",
            "total_ms",
            "fallback",
            "sha",
            "diff",
            "misses",
            "max",
        ]
    )
    data = {}
    for name in names:
        x = bench.load(t, name, 1920, 1080)
        x[:, :, 3] = 255
        ref = oracle(x[:, :, :3], 64)
        data[name] = x, ref, np.floor(ref + 0.5).astype(np.uint8)
    y = np.empty_like(x)
    hashes = {}
    jobs = [(name, m) for name in names for m in methods]
    for trial in range(-1, 3):
        rng.shuffle(jobs)
        for name, label in jobs:
            x, ref, gold = data[name]
            st = np.zeros(5, np.int32)
            tic = time.perf_counter_ns()
            if label == "fft":
                f, args, drop = engine.fft.job("fftd11", 64, x, y)
                f(*args)
                drop(args[0])
            else:
                engine.call(x, y, 64, label, st, rad)
            total = time.perf_counter_ns() - tic
            digest = sha256(y).hexdigest()
            assert hashes.setdefault((name, label), digest) == digest and np.all(
                y[:, :, 3] == 255
            )
            z = y[:, :, :3]
            err = np.abs(z - ref)
            wr.writerow(
                [
                    name,
                    label,
                    trial,
                    total * 1e-6,
                    int(st[4] < 0),
                    digest,
                    np.count_nonzero(z != gold),
                    np.count_nonzero(err > 0.500000001),
                    err.max(),
                ]
            )
            sys.stdout.flush()


if __name__ == "__main__":
    tails(*map(Path, sys.argv[1:4]), int(sys.argv[4]))
