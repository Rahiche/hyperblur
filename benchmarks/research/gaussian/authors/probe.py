"""Compare oscillation to local deviation. Offline design probe on the red channel."""

import sys
from pathlib import Path

import numpy as np
import scipy.ndimage as nd

from run_guard import photo
from variants import variants


def scores(x, s):
    t = np.array([1.0])
    for _ in range(6):
        t = np.convolve(t, np.ones(4) / 4)
    f = nd.convolve1d(x.astype(np.float32), t, axis=1, mode="nearest")[:, ::4]
    f = nd.convolve1d(f, t, axis=0, mode="nearest")[::4]
    n = s // 4
    g = np.pad(f, ((0, (-len(f)) % n), (0, (-f.shape[1]) % n)), mode="edge")
    v = g.reshape(len(g) // n, n, g.shape[1] // n, n)

    def a(profile, axis):
        sm = nd.convolve1d(profile, [0.25, 0.5, 0.25], axis=axis, mode="nearest")
        dif = abs(np.diff(sm, n=2, axis=2)).mean(axis=2)
        axial = nd.uniform_filter1d(dif, size=3, axis=1 - axis, mode="nearest")
        return axial

    e = np.maximum(a(v.mean(axis=1), 0), a(v.mean(axis=3).transpose(0, 2, 1), 1))
    rms = np.sqrt(nd.uniform_filter(v.var(axis=(1, 3)), 3, mode="nearest") + 1)
    return e, rms


def stats(t):
    for s, k, g, o, low, (x, i, j, r) in variants(t, -764577, 8):
        if (s, low) in ((32, 104), (64, 108), (80, 106)):
            e, f = scores(x[:, :, 0], s)
            print(
                "adverse",
                s,
                k,
                low,
                i,
                j,
                [
                    (
                        round(float(e[j // s + b, i // s + a]), 2),
                        round(float(f[j // s + b, i // s + a]), 2),
                    )
                    for a, b in [(0, 0), (5, 0), (-5, 0), (0, 5), (0, -5)]
                ],
            )
    for name in (t / "names").read_text().split():
        e, f = scores(photo(t, name)[:, :, 0], 64)
        print(name, np.percentile(e / f, [75, 95, 99, 99.9, 100]).round(3))


if __name__ == "__main__":
    stats(Path(sys.argv[1]))
