"""Measure actual pre-byte values plus the same correction. No cached outputs in timings."""

import csv
import ctypes as c
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import Rivals, bind
from run_guard import photo

from native import Native


def run(t, b, r, mode, seed, n):
    p, i = c.c_void_p, c.c_int
    lib = c.CDLL(str(r / "pass.dylib"))
    post = bind(
        lib, "finish_external", None, p, p, i, i, i, i, p, i, i, c.c_double, i, p
    )
    fft = Rivals(b)
    data = {k: photo(t, k) for k in (t / "names").read_text().split()}
    h, w = 2160, 3840
    dst = np.empty((h, w, 4), np.uint8)
    stats = np.empty(5, np.int32)
    start = time.perf_counter()
    pred = Native(r, mode)
    setup = time.perf_counter() - start
    print("plan ms", setup * 1000, file=sys.stderr, flush=True)
    rng = random.Random(seed)
    fields = "scene method trial total_ms front_ms post_ms fallback_ms third second full first enhanced diff sha"
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(fields.split())
    hashes = {}
    with open("results/coverage.csv") as f:
        widths = {
            a["scene"]: float(a["margin_min"]) + 1e-5
            for a in csv.DictReader(f)
            if a["mode"] == mode
        }
    jobs = [(k, label) for k in data for label in ("same", "cap", "lift")]
    for trial in range(-1, n):
        rng.shuffle(jobs)
        for k, label in jobs:
            x = data[k]
            width = 0 if label == "same" else widths[k]
            tic = time.perf_counter_ns()
            raw = pred.run(x)
            tic1 = time.perf_counter_ns()
            post(
                x.ctypes.data,
                dst.ctypes.data,
                w,
                h,
                64,
                int(mode == "ass"),
                raw,
                pred.pitch,
                pred.plane,
                width,
                int(label == "lift"),
                stats.ctypes.data,
            )
            if mode == "ass":
                del pred.img
            tic2 = time.perf_counter_ns()
            if stats[4] < 0:
                f, args, drop = fft.job("fftd11", 64, x, dst)
                f(*args)
                drop(args[0])
            end = time.perf_counter_ns()
            digest = sha256(dst).hexdigest()
            assert hashes.setdefault((k, label), digest) == digest
            ref = np.fromfile(t / ("main-fft-" + k + ".out"), np.uint8).reshape(
                dst.shape
            )
            diff = np.count_nonzero(dst != ref)
            if trial == n - 1:
                dst.tofile(r / (mode + "-" + label + "-" + k + ".out"))
            wr.writerow(
                [
                    k,
                    label,
                    trial,
                    (end - tic) * 1.0e-6,
                    (tic1 - tic) * 1.0e-6,
                    (tic2 - tic1) * 1.0e-6,
                    (end - tic2) * 1.0e-6,
                    *stats,
                    diff,
                    digest,
                ]
            )
            sys.stdout.flush()
    pred.close()


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:4]), sys.argv[4], int(sys.argv[5]), int(sys.argv[6]))
