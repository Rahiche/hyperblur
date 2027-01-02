"""Direct point checks near the half-integers. No FFT in the secondary test."""

import csv
import sys
from pathlib import Path

import numpy as np
from quality import oracle

from bound import UNIT, intervals
from inputs import NAMES
from protocol import All, get


def close(d):
    apps = All(d)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "scene",
            "row",
            "col",
            "channel",
            "fft",
            "lower_numerator",
            "upper_numerator",
            "unit",
            "nearest",
            "strip",
            "lsStrip",
            "tier3",
            "dct10",
            "fftd11",
        ]
    )
    # Fixed point one-dimensional tap intervals. Use 49-bit coefficients so that
    # each intermediate dot against bytes fits in uint64. Outer dot uses bignums.
    r = 320
    scale = 1 << 49
    g = intervals(64)
    a = np.array([v[0] * scale // UNIT for v in g.values()], np.uint64)
    b = np.array([(v[1] * scale + UNIT - 1) // UNIT for v in g.values()], np.uint64)
    assert sum(map(int, b)) * 255 < 1 << 64
    offsets = np.arange(-r, r + 1)
    for name in NAMES:
        x = get(d, name, 3840, 2160)
        ref = oracle(x[:, :, :3], 64)
        loc = np.argwhere(abs((ref - np.floor(ref)) - 0.5) < 1.0e-7)
        outs = []
        for m in ("strip", "lsStrip", "tier3", "dct10", "fftd11"):
            y = np.empty_like(x)
            apps.run(m, 64, x, y)
            outs.append(y[tuple(loc.T)])
        for index, (i, j, c) in enumerate(loc):
            patch = x[
                np.ix_((i + offsets).clip(0, 2159), (j + offsets).clip(0, 3839), [c])
            ][:, :, 0].astype(np.uint64)

            def cert(kernel, patch=patch):
                return sum(int(u) * int(v) for u, v in zip(kernel, patch @ kernel))

            lo, hi = cert(a), cert(b)

            def rounded(v):
                return (v + scale**2 // 2) // scale**2

            val = rounded(lo)
            assert val == rounded(hi) == int(ref[i, j, c] + 0.5)
            z.writerow(
                [
                    name,
                    i,
                    j,
                    c,
                    ref[i, j, c],
                    lo,
                    hi,
                    scale**2,
                    val,
                    *[v[index] for v in outs],
                ]
            )


if __name__ == "__main__":
    close(Path(sys.argv[1]))
