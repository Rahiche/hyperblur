"""Independent direct spatial checks of the ARM implementations."""

import csv
import sys
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from compare_cpu import Rivals, desc


def kernel(name, s):
    if name.startswith("dct"):
        k = int(name[3:].rstrip("f"))
        _, r = desc(name, s)
        i = np.arange(-r, r + 1)
        g = np.exp(-0.5 * (i / s) ** 2)
        g /= g.sum()
        cos = np.cos(np.outer(np.arange(1, k + 1) * 2 * np.pi / (2 * r + 1), i))
        return (1 + 2 * (g @ cos.T) @ cos) / (2 * r + 1)
    if name.startswith("fft"):
        g = np.exp(-0.5 * (np.arange(-5 * s, 5 * s + 1) / s) ** 2)
        return g / g.sum()
    poles = {
        "vyv2f": [1.69593 + 0.5996j, 1.69593 - 0.5996j],
        "vyv3": [1.4165 + 1.00829j, 1.4165 - 1.00829j, 1.86543],
        "vyv5": [
            0.8643 + 1.45389j,
            0.8643 - 1.45389j,
            1.61433 + 0.83134j,
            1.61433 - 0.83134j,
            1.87504,
        ],
    }[name]

    def v(q):
        a = np.array(poles) ** (1 / q)
        return (2 * a / (a - 1) ** 2).sum().real - s * s

    a = np.array(poles) ** (-1 / brentq(v, 0.25, s * 10))
    # Evaluate the two-sided impulse in frequency space from poles,
    # independently of the polynomial expansion and right-end state.
    w = np.exp(-2j * np.pi * np.fft.rfftfreq(32768))
    z = np.prod([(1 - b) / (1 - w * b) for b in a], axis=0)
    g = np.fft.irfft(abs(z) ** 2)
    return np.concatenate([g[-32 * s :], g[: 32 * s + 1]])


def image(x, g):
    def matrix(n):
        idx = np.arange(len(g)) - len(g) // 2
        return np.stack(
            [np.bincount(np.clip(idx + i, 0, n - 1), g, minlength=n) for i in range(n)]
        )

    a, b = matrix(x.shape[0]), matrix(x.shape[1])
    return np.stack([a @ x[:, :, k] @ b.T for k in range(4)], axis=-1)


def run(home):
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "method",
            "sigma",
            "radius",
            "max_over_half",
            "different",
            "values",
            "sigma_moment",
        ]
    )
    apps = Rivals(home)
    x = np.random.default_rng(9340515).integers(256, size=(193, 269, 4), dtype=np.uint8)
    x[:, 0, 0] = x[-1, :, 2] = 255
    x[0, :, 0] = x[:, -1, 1] = 0
    y = np.empty_like(x)
    for s in [32, 64, 96]:
        for m in (
            "dct3f",
            "dct5f",
            "dct3",
            "dct5",
            "dct8",
            "dct9",
            "dct10",
            "dct12",
            "dct16",
            "vyv2f",
            "vyv3",
            "vyv5",
            "fftf11",
            "fftd11",
            "fftd12",
        ):
            g = kernel(m, s)
            ref = image(x, g)
            f, p, release = apps.job(m, s, x, y)
            f(*p)
            release(p[0])
            err = abs(y - np.clip(ref, 0, 255))
            excess = float(err.max() - 0.5)
            moment = np.sqrt((g * (np.arange(len(g)) - len(g) // 2) ** 2).sum())
            z.writerow(
                [m, s, len(g) // 2, excess, (err > 0.500000001).sum(), err.size, moment]
            )
            if m.startswith("dct") and not m.endswith("f") or m.startswith("fftd"):
                assert excess < 1e-7


if __name__ == "__main__":
    run(Path(sys.argv[1]))
