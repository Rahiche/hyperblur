"""Interleave complete fresh frames. All times include scratch allocation and teardown."""

import csv
import ctypes as c
import os
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import bench
import numpy as np
import photos
from compare_cpu import Rivals, bind, radii
from run_guard import photo

import extra
import gallery


def scenes(group, t, r):
    if group == "main":
        for name in (t / "names").read_text().split():
            yield name, 64, photo(t, name), t / f"main-fft-{name}.out"
    elif group == "hard":
        import fixtures

        for s, kind, (x, *_) in fixtures.prior(t):
            name = f"w{s}-{kind}"
            yield name, s, x, t / f"hard-fft-{name}.out"
    elif group == "extra":
        for name in extra.names:
            yield name, 64, photos.read(r / "gallery", name), r / f"{name}.ref"
    elif group in ("held", "fresh", "small"):
        for name in gallery.names:
            x = photos.read(r / "gallery", name)
            for s in {"held": (64, 32, 96), "fresh": (64,), "small": (32, 96)}[group]:
                k = f"{name}{s}"
                yield (
                    k,
                    s,
                    x if s == 64 else x[540:1620, 960:2880].copy(),
                    r / f"{k}.ref",
                )
    else:
        raise ValueError(group)


class Library:
    def __init__(self, t, b, r):
        self.a = bench.Runner(t / "edge")
        p, i = c.c_void_p, c.c_int
        self.lib = c.CDLL(str(r / "shared.dylib"))
        if hasattr(self.lib, "setting"):
            self.a = bench.Runner(r)
            self.configure = bind(self.lib, "setting", None, i, i)
        self.dct = bind(self.lib, "dct", i, p, p, i, i, i, i, i, i, c.c_double, p, p)
        if hasattr(self.lib, "grid"):
            self.grid = bind(self.lib, "grid", i, p, p, i, i, i, i, i, p)
        self.fft = Rivals(b)

    def call(self, x, y, s, label, st, rad, cap=None):
        h, w = x.shape[:2]
        src, dst, stats = x.ctypes.data, y.ctypes.data, st.ctypes.data
        if "_" in label:
            control, label = label.split("_")
            threshold, more = (
                (-1 if control[0] == "p" else 500, int(control[1:]))
                if control[0] in ("p", "z")
                else {
                    "base": (-1, 0),
                    "safe": (-1, 1),
                    "tight": (500, 1),
                    "always": (-1, 2),
                }[control]
            )
            self.configure(threshold, more)
        if label in ("hb", "hbDot"):
            p = self.a.create(w, h, s, 55 if label == "hb" else 57)
            assert p
            self.a.apply(p, src, 4 * w, dst, 4 * w, None)
            self.a.stats(p, stats)
            self.a.drop(p)
        elif label.startswith("grid"):
            err = self.grid(
                src,
                dst,
                w,
                h,
                s,
                int(label[4:].replace("Dot", "")),
                57 if "Dot" in label else 55,
                stats,
            )
            assert not err
        else:
            k = int("".join(i for i in label if i.isdigit()))
            strategy = (
                0
                if label.startswith("raw")
                else 57
                if label.startswith(("dot", "plain"))
                else 55
            )
            delta = (
                1e-5
                if label.startswith(("tight", "dot"))
                else 5e-6
                if label.startswith("five")
                else 0
            )
            err = self.dct(
                src, dst, w, h, s, k, int(rad[k - 1]), strategy, delta, stats, cap
            )
            assert not err
        if st[4] < 0:
            f, args, drop = self.fft.job("fftd11", s, x, y)
            f(*args)
            drop(args[0])


def run(t, b, r, group, seed, n, methods):
    engine = Library(t, b, r / "upgrade" if os.environ.get("HB_UPGRADE") else r)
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
    rad = {s: radii(s) for s, x, y in data.values()}
    workspace = {}
    for _, x, _ in data.values():
        workspace[x.shape] = np.empty_like(x)
    for trial in range(-2 if n >= 3 else -1, n):
        rng.shuffle(jobs)
        for name, label in jobs:
            s, x, ref = data[name]
            y = workspace[x.shape]
            h, w = x.shape[:2]
            if trial < 0:
                y.fill(0)
            stats = np.zeros(5, np.int32)
            tic = time.perf_counter_ns()
            engine.call(x, y, s, label, stats, rad[s])
            total = time.perf_counter_ns() - tic
            digest = sha256(y).hexdigest()
            if (name, label) not in hashes:
                hashes[name, label] = (
                    digest,
                    np.count_nonzero(y != ref),
                    np.abs(y.astype(np.int16) - ref).max(),
                )
            old, diff, peak = hashes[name, label]
            assert digest == old
            wr.writerow(
                [name, w, h, s, label, trial, total / 1.0e6, *stats, diff, peak, digest]
            )
            sys.stdout.flush()


if __name__ == "__main__":
    run(
        *map(Path, sys.argv[1:4]),
        sys.argv[4],
        int(sys.argv[5]),
        int(sys.argv[6]),
        sys.argv[7:],
    )
