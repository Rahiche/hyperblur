"""Independent stress test. A single stroke near the cutoff, never using fitted masks."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from quality import direct

from run_guard import Run


def strokes(seed, count):
    rng = np.random.default_rng(seed)
    for s in [32, 48, 64, 80, 96]:
        cut = 5 * s
        u = np.arange(-cut, cut + 1)
        k = np.exp(-0.5 * (u / s) ** 2)
        k /= k.sum()
        for i in range(count):
            y = cut + int(rng.integers(16, 48))
            x = cut + int(rng.integers(16, 48))
            d = int(rng.integers(-4, 5))
            width = int(rng.integers(1, 5))
            amp = int(rng.integers(120, 241))
            level = int(rng.integers(1, 256 - amp))
            n = 2 * cut + 96
            src = np.full((n, n, 4), 115, np.uint8)
            src[:, :, 3] = 255
            a = src[:, :, i % 3]
            a.fill(level)
            edge = x + cut + d
            a[:, edge : edge + width] += amp
            delta = 10.0 ** rng.uniform(-7, -5.3) * (-1 if i % 2 else 1)
            desired = level + 0.5 + delta
            remain = desired - k @ a[y, x - cut : x + cut + 1]
            # Put the requested half-value near the center with a compact
            # patch, then select small weights to finish the adjustment.
            for jj in range(-10, 11):
                for ii in range(-10, 11):
                    w = k[cut + jj] * k[cut + ii]
                    t = int(np.clip(round(remain / w), -level, 255 - level))
                    a[y + jj, x + ii] = level + t
                    remain -= t * w
                    if abs(remain) < w / 2:
                        break
                if abs(remain) < w / 2:
                    break
            for ii in range(12, cut - 8):
                w = k[cut + ii] * k[cut]
                if abs(remain) > 0.5 * w:
                    t = int(np.clip(round(remain / w), -level, 255 - level))
                    a[y, x + ii] = level + t
                    remain -= t * w
            if i % 4 >= 2:
                a[:, :] = 255 - a
                desired = 255 - desired
            if (i // 2) % 2:
                src = src.transpose(1, 0, 2).copy()
                x, y = y, x
            r = direct(src, s, np.array([y]), np.array([x]))[0, 0, i % 3]
            assert abs(r - desired) < 6.0e-8
            yield src, x, y, i % 3, s, d, width, amp, r


def test(t, b, seed, n, modes):
    app = Run(t, b)
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "sigma",
            "offset",
            "thickness",
            "amplitude",
            "sha",
            "x",
            "y",
            "channel",
            "reference",
            "mode",
            "value",
            "wrong",
            "enhanced",
        ]
    )
    for x, i, j, c, s, d, w, a, r in strokes(seed, n):
        y = np.empty_like(x)
        key = sha256(x).hexdigest()
        for m in modes or ("old", "47", "16", "fft"):
            st = np.zeros(5, np.int32)
            app.apply(x, y, s, m, st)
            v = int(y[j, i, c])
            out.writerow([s, d, w, a, key, i, j, c, r, m, v, int(v != round(r)), st[4]])
            if m == "fft":
                assert v == round(r)
        sys.stdout.flush()


if __name__ == "__main__":
    test(
        Path(sys.argv[1]),
        Path(sys.argv[2]),
        int(sys.argv[3]),
        int(sys.argv[4]),
        sys.argv[5:],
    )
