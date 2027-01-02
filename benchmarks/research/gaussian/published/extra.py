"""Supplementary, post-hoc stronger exact-output controls on the same native crops."""

import csv
import ctypes as ct
import random
import sys
from hashlib import sha256
from pathlib import Path
from time import perf_counter_ns as now

import numpy as np
from quality import metrics, oracle

from compare_cpu import bind, radii
from inputs import NAMES, photo
from protocol import All

OPTIONS = ("strip", "lsStrip", "dct8Dot", "blender")


def run(home, seed):
    z = csv.writer(sys.stdout, lineterminator="\n")
    apps = All(home)
    p = ct.c_void_p
    i = ct.c_int
    blender = bind(
        ct.CDLL(str(home / "blender/blender.so")),
        "blender",
        None,
        p,
        p,
        i,
        i,
        ct.c_float,
    )
    check = ct.CDLL(str(home / "extra.dylib"))
    make = bind(check, "make", p, i, i, i, i, i)
    call = bind(check, "run_filter", None, p, p, p)
    free = bind(check, "destroy", None, p)
    radius = int(radii(64)[7])
    assert radius == 320

    def invoke(m, x, y):
        if m == "blender":
            blender(x.ctypes.data, y.ctypes.data, 3840, 2160, 64)
        elif m == "dct8Dot":
            h = make(3840, 2160, 64, 14, radius)
            assert h
            call(h, x.ctypes.data, y.ctypes.data)
            free(h)
        else:
            f, args, drop = apps.job(m, 64, x, y)
            if f(*args):
                raise RuntimeError
            drop(args[0])

    def asbyte(a):
        if a.dtype == np.uint8:
            return a
        assert np.isfinite(a).all()
        return np.clip(np.floor(a.astype(float) * 255 + 0.5), 0, 255).astype(np.uint8)

    if seed == "score":
        z.writerow(
            [
                "scene",
                "w",
                "h",
                "sigma",
                "method",
                "sha",
                "psnr",
                "rmse",
                "edge",
                "peak",
                "miss",
                "outer",
                "p99",
                "different",
                "alpha",
                "nearest_sha",
            ]
        )
        for name in NAMES:
            x = photo(home, name)
            ref = oracle(x[:, :, :3], 64)
            a = np.full_like(x, 255)
            a[:, :, :3] = np.floor(ref + 0.5)
            for m in OPTIONS:
                src = x if m != "blender" else x.astype(np.float32) / 255
                y = np.full_like(src, 33)
                invoke(m, src, y)
                y = asbyte(y)
                z.writerow(
                    [
                        name,
                        3840,
                        2160,
                        64,
                        m,
                        sha256(y).hexdigest(),
                        *metrics(y[:, :, :3], ref),
                        np.count_nonzero(a[:, :, :3] != y[:, :, :3]),
                        np.max(255 - y[:, :, 3]),
                        sha256(a).hexdigest(),
                    ]
                )
        return
    z.writerow(["scene", "w", "h", "sigma", "method", "trial", "position", "ms", "sha"])
    x = {n: photo(home, n) for n in NAMES}
    xf = {n: v.astype(np.float32) / 255 for n, v in x.items()}
    y = np.empty_like(next(iter(x.values())))
    yf = np.empty_like(next(iter(xf.values())))
    rng = random.Random(int(seed))
    jobs = [(m, n) for n in NAMES for m in OPTIONS]
    expected = {}
    for t in range(-2, 4):
        rng.shuffle(jobs)
        for j, (m, n) in enumerate(jobs):
            src, dst = (xf[n], yf) if m == "blender" else (x[n], y)
            start = now()
            invoke(m, src, dst)
            ms = (now() - start) / 1e6
            _ = int(dst[j, t, 0])
            if t in (-2, 3):
                digest = sha256(asbyte(dst)).hexdigest()
                assert expected.setdefault((n, m), digest) == digest
            if t >= 0:
                z.writerow([n, 3840, 2160, 64, m, t, j, ms, expected[n, m]])
        sys.stdout.flush()


if __name__ == "__main__":
    run(Path(sys.argv[1]), sys.argv[2])
