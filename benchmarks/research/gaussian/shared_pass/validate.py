"""Independent new references and direct-sum checks of FP64 recurrence."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import radii
from quality import direct, oracle

from match import Library, scenes


def reference(t, b, r):
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        [
            "scene",
            "sigma",
            "width",
            "height",
            "input",
            "reference",
            "probe_error",
            "distance_to_half",
        ]
    )
    for k, s, x, path in scenes(sys.argv[4], t, r):
        h, w = x.shape[:2]
        rgb = x[:, :, :3]
        gold = oracle(rgb, s)
        rows = np.linspace(0, h - 1, 17).astype(int)
        cols = np.linspace(0, w - 1, 19).astype(int)
        e = np.max(np.abs(gold[np.ix_(rows, cols)] - direct(rgb, s, rows, cols)))
        y = np.full_like(x, 255)
        y[:, :, :3] = np.floor(gold + 0.5).astype(np.uint8)
        dist = 0.5 - np.max(np.abs(gold - np.rint(gold)))
        assert e < 2.0e-10 and dist > e * 3
        y.tofile(path)
        wr.writerow([k, s, w, h, sha256(x).hexdigest(), sha256(y).hexdigest(), e, dist])
        sys.stdout.flush()


def weights(s, r, k, n, positions):
    j = np.arange(-r, r + 1)
    g = np.exp(-0.5 * (j / s) ** 2)
    c = np.cos(2 * np.pi / (2 * r + 1) * np.outer(np.arange(1, k + 1), j))
    u = (1 + 2 * (c @ (g / g.sum())) @ c) / (2 * r + 1)
    return np.stack(
        [np.bincount((j + i).clip(0, n - 1), u, minlength=n) for i in positions]
    )


def verify(t, b, r):
    a = Library(t, b, r)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(["w", "h", "sigma", "order", "radius", "probes", "peak_error"])
    rng = np.random.default_rng(4526)
    for w, h, s in [
        (13, 9, 32),
        (441, 658, 48),
        (3903, 359, 64),
        (289, 2311, 80),
        (1920, 1080, 96),
    ]:
        rad = radii(s)
        x = rng.integers(0, 256, size=(h, w, 4), dtype=np.uint8)
        x[:, :, 3] = 255
        y = np.empty_like(x)
        cap = np.empty((h, w, 3), np.float64)
        rows = np.unique(np.linspace(0, h - 1, 17).astype(int))
        cols = np.unique(np.linspace(0, w - 1, 19).astype(int))
        for k in range(6, 11):
            rr = rad[k - 1]
            a.call(x, y, s, "raw" + str(k), np.zeros(5, np.int32), rad, cap.ctypes.data)
            A = weights(s, rr, k, h, rows)
            B = weights(s, rr, k, w, cols)
            z = np.stack([(A @ x[:, :, j]) @ B.T for j in range(3)], -1)
            err = np.abs(z - cap[np.ix_(rows, cols)]).max()
            assert err < 5e-8 and np.array_equal(
                y[:, :, :3], np.floor(cap + 0.5).clip(0, 255).astype(np.uint8)
            )
            assert y[:, :, 3].min() == 255
            wr.writerow([w, h, s, k, rr, z.size, err])


if __name__ == "__main__":
    (reference if sys.argv[4] in ("extra", "held") else verify)(
        *map(Path, sys.argv[1:4])
    )
