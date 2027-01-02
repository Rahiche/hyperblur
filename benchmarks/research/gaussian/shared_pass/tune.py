import csv
import ctypes as c
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import bench
import numpy as np
from compare_cpu import bind

from match import Library, scenes


class Experiment(Library):
    def __init__(self, t, b, r):
        super().__init__(t, b, r)
        self.a = bench.Runner(r / "ladder")
        self.configure = bind(
            c.CDLL(str(r / "ladder/run.dylib")), "setting", None, c.c_int, c.c_int
        )

    def eval(self, x, y, s, label, stats):
        self.configure(int(label[1:]), 2 if label[0] in "AF" else int(label[0] in "SD"))
        self.call(x, y, s, "hbDot" if label[0] in "dDF" else "hb", stats, None)


def tune(t, b, r, group, seed, n, methods):
    eng = Experiment(t, b, r)
    data = {
        name: (s, x, np.fromfile(path, np.uint8).reshape(x.shape))
        for name, s, x, path in scenes(group, t, r)
    }
    rng = random.Random(seed)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        [
            "scene",
            "width",
            "height",
            "sigma",
            "method",
            "trial",
            "total_ms",
            "third",
            "second",
            "full",
            "first",
            "enhanced",
            "diff",
            "max",
            "sha",
        ]
    )
    hashes = {}
    jobs = [(k, label) for k in data for label in methods]
    workspace = {x.shape: np.empty_like(x) for s, x, ref in data.values()}
    for trial in range(-2 if n >= 3 else -1, n):
        rng.shuffle(jobs)
        for name, label in jobs:
            s, x, ref = data[name]
            y = workspace[x.shape]
            h, w = x.shape[:2]
            stats = np.zeros(5, np.int32)
            tic = time.perf_counter_ns()
            eng.eval(x, y, s, label, stats)
            total = time.perf_counter_ns() - tic
            digest = sha256(y).hexdigest()
            assert hashes.setdefault((name, label), digest) == digest
            diff = np.count_nonzero(y != ref)
            peak = 0 if not diff else np.abs(y.astype(np.int16) - ref).max()
            wr.writerow(
                [name, w, h, s, label, trial, total / 1.0e6, *stats, diff, peak, digest]
            )
            sys.stdout.flush()


if __name__ == "__main__":
    tune(
        *map(Path, sys.argv[1:4]),
        sys.argv[4],
        int(sys.argv[5]),
        int(sys.argv[6]),
        sys.argv[7:],
    )
