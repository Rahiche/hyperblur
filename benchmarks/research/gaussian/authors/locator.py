"""Estimate projection error of the four failing single strokes without fitted C++ weights."""

import csv
import sys
from functools import cache
from pathlib import Path

import numpy as np

from cutoff import strokes


@cache
def kernel(s, d):
    h = np.array([1.0])
    for _ in range(6):
        h = np.convolve(h, np.full(d, 1.0 / d))
    r = len(h) // 2
    m = 5 * s // d + 7
    n = (m + 2) * d + r
    pos = np.arange(-n, n + 1)
    u = pos[:, None] - np.arange(-m, m + 1) * d
    design = h[np.clip(u + r, 0, 2 * r)] * (abs(u) <= r)
    g = pos[:, None] - np.arange(d)
    target = np.exp(-0.5 * (g / s) ** 2) * (abs(g) <= 5 * s)
    v = np.linalg.lstsq(design, target, rcond=None)[0]
    return (design @ (v / v.sum(axis=0))).T, n


def point(x, i, j, s, d):
    rows, n = kernel(s, d)

    def at(j, w):
        a = rows[j % len(rows)]
        return np.bincount(
            (np.arange(-n, n + 1) + j - j % d).clip(0, w - 1), a, minlength=w
        )

    return at(j, x.shape[0]) @ x @ at(i, x.shape[1])


if __name__ == "__main__":
    rows = [
        r
        for r in csv.DictReader(
            (Path(sys.argv[1]) / "cutoff.csv").read_text().splitlines()
        )
        if r["mode"] == "47"
    ]
    for row, (x, i, j, c, s, d, w, a, r) in zip(rows, strokes(271831, 20)):
        if row["wrong"] == "1":
            y = x[:, :, c].astype(float)
            print(
                s,
                c,
                i,
                j,
                "target and projected offset (microcodes)",
                *[
                    round(float((t - round(r - 0.5) - 0.5) * 1.0e6), 2)
                    for t in [r] + [point(y, i, j, s, D) for D in [16, 8, 4]]
                ],
            )
