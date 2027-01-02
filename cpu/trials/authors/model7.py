"""Independent ideal filter calculation and adverse inputs. Double precision.
This does not certify machine floating point or the rounding decisions."""

import csv
import sys
from math import lcm

import numpy as np

from bench import Runner


def model(sigma, deep=False):
    d = 4 if sigma == 16 else (16 if deep and sigma >= 64 else 8)
    s = sigma // 4
    # Six d-wide boxes form the action of a retained analysis coefficient.
    h = np.array([1.0])
    for _ in range(6):
        h = np.convolve(h, np.ones(d) / d)
    r = len(h) // 2
    m = int(np.ceil(5 * sigma / d)) + 7
    # Common support includes all reconstruction nodes for every phase.
    lim = (m + 1) * d + r + 5 * s
    t = np.arange(-lim, lim + 1)

    def g(offset):
        a = np.exp(-0.5 * ((t - offset) / sigma) ** 2) * (abs(t - offset) <= 5 * sigma)
        return a / a.sum()

    def translated(delta):
        return h[np.clip(delta + r, 0, r + r)] * (abs(delta) <= r)

    a = translated(t[:, None] - d * np.arange(-m, m + 1))
    # QR/SVD dense least squares independent of the C++ banded Cholesky.
    b = np.linalg.lstsq(a, np.stack([g(i) for i in range(d)], 1), rcond=None)[0]
    b /= b.sum(0)
    basis = a @ b

    def center(x):
        return np.roll(basis[:, x % d], x // d * d)

    def interp(u):
        j = np.arange(-3, 5)
        weight = np.exp(0.25 * ((u - j) * s / sigma) ** 2)
        for i in range(8):
            for k in range(8):
                if i != k:
                    weight[i] *= (u - j[k]) / (i - k)
        return weight / weight.sum()

    rows = []
    for pos in range(lcm(d, s)):
        c = pos // s * s
        w = interp((pos - c) / s)
        approx = w @ np.stack([center(c + s * k) for k in range(-3, 5)])
        rows.append((pos, approx, g(pos), center(pos), np.abs(w).sum()))
    return rows, lim, d


def run(r, deep=False):
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "sigma",
            "grid",
            "phases",
            "nominal_l1",
            "ideal_bound",
            "direct_bound",
            "phase",
            "adverse_unrounded",
            "ref",
            "dual",
            "guard",
            "guard3",
            "precise",
            "trigger_margin",
        ]
    )
    for s in (16, 32, 48, 64, 80, 96):
        rows, lim, d = model(s, deep)
        pos, a, b, _, _ = max(rows, key=lambda u: np.abs(u[1] - u[2]).sum())
        e = np.abs(a - b).sum()
        f = max(np.abs(g - q).sum() for _, _, g, q, _ in rows)
        # Make an input that realizes the signed two-axis kernel discrepancy
        # for that phase, translated to an interior point. Tune source pixels
        # so that even a tiny residual can become a byte rounding difference.
        delta = np.outer(a, a) - np.outer(b, b)
        orig = 255 * (delta > 0).astype(np.uint8)
        # Blend with a flat field and apply a small offset to reach a half-code.
        # Visit pixels in descending order of contribution to the reference.
        x = np.clip(np.rint(orig.astype(float) * 0.96 + 5), 0, 255)
        value = b @ x @ b
        target = np.floor(value) + 0.5 - 0.000025
        coeff = np.outer(b, b)
        idx = np.argsort(-coeff.ravel())
        left = target - value
        for j in idx:
            u = coeff.flat[j]
            if u < 1e-13 or abs(left) < 1e-10:
                break
            update = np.clip(np.rint(left / u), -x.flat[j], 255 - x.flat[j])
            x.flat[j] += update
            left -= u * update
        value = b @ x @ b
        n = ((2 * lim + 1 + 31) // 16) * 16
        # Position local sample zero at a multiple of both strides.
        t = ((lim + pos) // lcm(d, s // 4) + 1) * lcm(d, s // 4)
        n = max(n, t + lim + 1)
        image = np.full((n, n, 4), 115, np.uint8)
        image[t - lim : t + lim + 1, t - lim : t + lim + 1, 0] = x
        image[:, :, 3] = 255
        out = np.empty_like(image)
        vals = []
        for name in ("dual", "guard", "guard3", "precise"):
            func, args, drop = r.bind(name, s, image, out)
            if func(*args):
                raise RuntimeError
            drop(args[0])
            vals.append(out[t + pos, t + pos, 0])
        raw = a @ x @ a
        assert abs(value - raw) <= 128 * (2 * e + e**2) + 1e-8
        z.writerow(
            [
                s,
                d,
                len(rows),
                e,
                128 * (2 * e + e**2),
                128 * (2 * f + f**2),
                pos,
                raw,
                value,
                *vals,
                abs(raw - np.floor(raw) - 0.5),
            ]
        )


if __name__ == "__main__":
    run(Runner(sys.argv[1]), "--deep" in sys.argv)
