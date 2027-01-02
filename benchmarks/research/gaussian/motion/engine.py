"""One-shot, opaque RGBA. Never cache rendered output between timed calls."""

import csv
import ctypes as ct
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import bind
from run import Apps
from run_guard import Run, photo


class Engine:
    def __init__(self, t, b, m):
        self.old = Run(t, b)
        self.apps = Apps(b / "controls")
        self.m = m
        self.extra = bind(
            ct.CDLL(str(m / "extra.dylib")),
            "extra",
            None,
            ct.c_void_p,
            ct.c_void_p,
            ct.c_int,
            ct.c_int,
            ct.c_double,
            ct.c_int,
            ct.c_int,
        )

    def apply(self, x, y, s, name):
        h, w = x.shape[:2]
        if name in ("default", "fast", "tier3"):
            f, a, drop = self.apps.job(name, s, x, y)
            ret = f(*a)
            drop(a[0])
            assert not ret
        elif name.startswith("a_"):
            _, t, u = name.split("_")
            self.extra(x.ctypes.data, y.ctypes.data, w, h, s, int(t), int(u))
        elif name.startswith("ass"):
            code = self.old.ass(x.ctypes.data, y.ctypes.data, w, h, int(name[3:]), s)
            assert not code
        elif name == "fft":
            self.old.apply(x, y, s, name)
        else:
            raise ValueError(name)


def timing(t, b, m, seed, n, methods):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow("scene trial width height sigma method ms digest".split())
    engine = Engine(t, b, m)
    rng = random.Random(seed)
    ims = {k: photo(t, k) for k in (t / "names").read_text().split()}
    for w, h, s in [(3840, 2160, 64), (1920, 1080, 32)]:
        y = np.empty((h, w, 4), np.uint8)
        data = {
            k: (im if w == 3840 else im[540:1620, 960:2880].copy())
            for k, im in ims.items()
        }
        jobs = [(k, a) for k in data for a in methods]
        hashes = {}
        for trial in range(-2, n):
            rng.shuffle(jobs)
            for k, a in jobs:
                x = data[k]
                ti = time.perf_counter_ns()
                engine.apply(x, y, s, a)
                ms = (time.perf_counter_ns() - ti) / 1e6
                digest = sha256(y).hexdigest()
                assert hashes.setdefault((k, a), digest) == digest
                writer.writerow([k, trial, w, h, s, a, ms, digest])
            sys.stdout.flush()


if __name__ == "__main__":
    timing(*map(Path, sys.argv[1:4]), int(sys.argv[4]), int(sys.argv[5]), sys.argv[6:])
