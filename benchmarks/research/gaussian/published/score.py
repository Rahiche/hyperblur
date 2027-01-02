"""Numerically independent scoring, with clamped source sums at grid probes."""

import csv
import ctypes
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from quality import direct, metrics, oracle

from compare_cpu import bind
from protocol import JAVA, METHODS, All, get, inputs


def java_result(d, name, m, x):
    return (
        np.fromfile(d / (name + "-" + m + ".out"), np.uint8)
        .reshape(x.shape)[:, :, [2, 1, 0, 3]]
        .copy()
    )


def score(d, g):
    z = csv.writer(sys.stdout, lineterminator="\n")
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
            "gap",
            "alpha",
            "probes",
            "last",
            "second",
            "source",
            "first",
            "limit",
            "nearest_sha",
            "near_ties",
        ]
    )
    apps = All(d)
    for names, w, h, s in inputs(g):
        for name in names:
            x = get(d, name, w, h)
            H, W = x.shape[:2]
            src = x[:, :, :3]
            ref = oracle(src, s)
            rows = np.linspace(0, H - 1, 17, dtype=int)
            cols = np.linspace(0, W - 1, 19, dtype=int)
            gap = float(
                np.max(abs(ref[np.ix_(rows, cols)] - direct(src, s, rows, cols)))
            )
            assert gap < 1e-9
            nearest = np.clip(np.floor(ref + 0.5), 0, 255).astype(np.uint8)
            ties = int((np.abs(ref - nearest.astype(float)) >= 0.499999999).sum())
            img = np.full_like(x, 255)
            img[:, :, :3] = nearest
            key = sha256(img).hexdigest()
            for m in METHODS[g] + (JAVA if g == "main" else ()):
                if m in JAVA:
                    y = java_result(d, name, m, x)
                    stat = [0] * 5
                else:
                    y = np.full_like(x, 79)
                    stat = apps.run(m, s, x, y)
                alpha = 0
                if np.all(x[:, :, 3] == 255):
                    alpha = np.max(255 - y[:, :, 3])
                    assert alpha == 0, (g, name, s, m, alpha)
                rgb = y[:, :, :3]
                unequal = np.count_nonzero(rgb != nearest)
                maxdiff = int(np.max(abs(rgb.astype(np.int16) - nearest)))
                digest = sha256(y).hexdigest()
                z.writerow(
                    [
                        name,
                        W,
                        H,
                        s,
                        m,
                        digest,
                        *metrics(rgb, ref),
                        unequal,
                        maxdiff,
                        alpha,
                        gap,
                        *stat,
                        key,
                        ties,
                    ]
                )
            sys.stdout.flush()


def diagnostic(d):
    apps = All(d)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "scene",
            "sigma",
            "x",
            "y",
            "channel",
            "initial",
            "coarse",
            "previous",
            "strip",
            "reference",
        ]
    )
    for name, w, h, s in [
        ("city", 3840, 2160, 64),
        ("mountain", 3840, 2160, 64),
        ("city", 1920, 1080, 32),
        ("city", 1920, 1080, 96),
    ]:
        x = get(d, name, w, h)
        ref = oracle(x[:, :, :3], s)
        y = np.empty_like(x)
        f, p, drop = apps.job("trace", s, x, y)
        if f(*p):
            raise RuntimeError
        data = np.zeros((w * h // 512 + 120, 7))
        size = bind(
            apps.new.lib, "dump", ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p
        )(p[0], data.ctypes.data)
        drop(p[0])
        for a in data[:size]:
            j, i, c = map(int, a[:3])
            z.writerow([name, s, j, i, c, *a[3:], ref[i, j, c]])


if __name__ == "__main__":
    if sys.argv[2] == "diagnostic":
        diagnostic(Path(sys.argv[1]))
    else:
        score(Path(sys.argv[1]), sys.argv[2])
