"""Construct actual black/white pairs and test complete encoders, no synthetic
coefficient injection. This checks the sharp upper bounds, not the topology."""

import csv
import sys

import numpy as np

from bounds import BITS, DEN, S, coefficients, joint, spectra
from model import (
    C,
    blur,
    decode,
    direct,
    encode,
    forward,
    inverse,
    local,
    moments,
    phi,
    pixels,
)


def worst(row, mode, phase, n=36):
    # Put all incident H coefficients at one cell in phase, then put
    # the available pixel amplitude in the more sensitive of base or contrast.
    assert n >= 34 and n % 2 == 0
    t = np.arange(n)
    g = np.pad(np.array(row, dtype=float) / DEN, (0, n - len(row)))
    g = g[np.minimum(t, n - t)]
    dg = g - np.roll(g, 1)
    r = np.where(np.outer(dg, dg) < 0, -1.0, 1.0) * (-1.0) ** np.add.outer(t, t)
    a = np.zeros((n, n, S, S))
    b = a.copy()
    for y, x, m, v in coefficients(row, mode, phase):
        amt = np.einsum("i,ijk->jk", np.array(v, dtype=float), phi)
        z = np.where(float(abs(m)) > amt, -np.sign(float(m)), (-1.0) ** (x + y))
        a[y, x] = C - C * z
        b[y, x] = C + C * np.where(float(abs(m)) > amt, -z, z)

    def shift(x):
        return np.roll(x, phase, (0, 1))

    return pixels(shift(a)), pixels(shift(b)), shift(r)


def check(a, b, r, mode, row, phase):
    for plane in (a, b):
        assert np.all((plane == 0) | (plane == 255))
    base, q = moments(a, b)
    assert np.allclose(inverse(forward(q)), q, atol=1e-10, rtol=0)
    v = direct(a, b, r)
    assert np.max(abs(v - local(base, q, r))) < 1e-10
    z = encode(base, q, mode)
    assert z.size == r.size * 4
    approx = local(*decode(z, mode), r)
    target = float(joint(row, mode, phase))
    got = blur(v - approx, row)[phase]
    assert abs(got - target) < 1e-9, (mode, got, target)
    if mode == "shared":
        assert np.max(abs((approx - v).sum(0))) < 1e-9
        assert np.max(abs((approx - v).sum(1))) < 1e-9
    return target, got


def main():
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(["sigma", "method", "oy", "ox", "exact", "raster", "abs_gap"])
    for family, s, row in spectra():
        if family != "fit5p4":
            continue
        for mode in ["shared", "linear", "cubic", "quarter", "quincunx"]:
            for phase in BITS:
                v, u = check(*worst(row, mode, phase), mode, row, phase)
                w.writerow([s, mode, *phase, v, u, abs(v - u)])
    # Two opposite checkerboard inputs have identical three-field contrast
    # codes and opposite filtered errors. Check the full field collision.
    p = (-1.0) ** np.indices((36, 36)).sum(0)
    a = np.repeat(np.repeat(C + C * p, S, 0), S, 1)
    b = 255 - a
    z = encode(*moments(a, b), "shared")
    assert not np.any(z) and np.array_equal(z, encode(*moments(b, a), "shared"))
    rng = np.random.default_rng(4099)
    a, b = rng.uniform(0, 255, (2, 192, 256))
    r = rng.uniform(-1, 1, (6, 8))
    exact = direct(a, b, r)
    m, q = moments(a, b)
    assert np.max(abs(exact - local(m, q, r))) < 1e-10
    err = local(*decode(encode(m, q, "shared"), "shared"), r) - exact
    assert max(np.max(abs(err.sum(d))) for d in (0, 1)) < 1e-9


if __name__ == "__main__":
    main()
