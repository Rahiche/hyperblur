"""Mask and raster attacks. Alternation produces lower witnesses only."""

import csv
import sys
from fractions import Fraction as F
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from model import (
    blur,
    direct,
    local,
    moments,
    phi,
    pixels,
)

from mixbound import DEN, C, bound, group_bound, leakage, spectra
from mixed import MAIN, THIRD, decode4, encode4, mask_form, residual_form, transpose

N = 36


def optimize(r, row, rule):
    # Exact maximizing source for fixed mask and origin. Skip inactive cells.
    a, q = transpose(r, row, rule)
    y, x = np.where((abs(a) + np.max(abs(q), axis=0)) > 0)
    v = q[:, y, x].T @ phi.reshape(4, -1)
    base = abs(a[y, x, None]) >= abs(v)
    m = np.zeros_like(a)
    d = np.zeros_like(q)
    m[y, x] = np.where(a[y, x] >= 0, 127.5, -127.5) * base.mean(1)
    contrast = np.where(base, 0.0, np.where(v >= 0, 127.5, -127.5))
    d[:, y, x] = (contrast @ phi.reshape(4, -1).T).T / 1024
    score = np.sum(a * m) + np.sum(d * q)
    return m, d, score


def raster(r, row, rule):
    a, q = transpose(r, row, rule)
    v = (q.reshape(4, -1).T @ phi.reshape(4, -1)).reshape(N, N, 32, 32)
    d = np.where(
        abs(a[:, :, None, None]) >= abs(v), 0.0, np.where(v >= 0, 127.5, -127.5)
    )
    m = np.where(d == 0, np.where(a[:, :, None, None] >= 0, 127.5, -127.5), 0.0)
    return pixels(127.5 + m - d), pixels(127.5 + m + d)


def test(row, rule):
    rng = np.random.default_rng(449)
    y, x = np.indices((N, N))
    g = np.arange(N)
    u = np.array(row)[np.minimum(np.minimum(g, N - g), 11)] / DEN
    u[np.minimum(g, N - g) > 11] = 0
    p = (-1.0) ** (x + y)
    sig = np.where(u - np.roll(u, 1) < 0, -1.0, 1.0)
    signs = np.outer(sig, sig)
    starts = [p * signs, -p * signs, p, -p, signs, np.ones_like(p), -np.ones_like(p)]
    starts += [rng.choice([-1.0, 1.0], size=(N, N)) for _ in range(10)]
    best = -1
    first = []
    for r in starts:
        prev = -1
        for k in range(9):
            m, q, score = optimize(r, row, rule)
            assert score >= prev - 1e-8
            b, a = mask_form(m, q, row, rule)
            assert abs(score - b - np.sum(a * r)) < 1e-8
            if not k:
                first.append(score)
            if score > best:
                best = score
                winning = r.copy()
            if score - prev < 1e-9:
                break
            prev = score
            r = np.where(a >= 0, 1.0, -1.0)
    a, b = raster(winning, row, rule)
    for img in (a, b):
        assert ((img == 0) | (img == 255)).all()
    m, q = moments(a, b)
    v = blur(direct(a, b, winning), row)
    got = decode4(encode4(m, q, rule), winning, row, rule)
    assert abs(v[0, 0] - got[0, 0] - best) < 1e-9
    assert abs(best - residual_form(m, q, winning, row, rule)) < 1e-9
    return first[0], max(first), best, np.max(abs(got - v))


def check(row, rule):
    rng = np.random.default_rng(141)
    m, q, r = (
        rng.normal(size=(N, N)),
        rng.normal(size=(4, N, N)),
        rng.uniform(-1, 1, (N, N)),
    )
    z = encode4(m, q, rule)
    assert z.shape == (4, N, N)
    v = decode4(z, r, row, rule)

    def roll(a):
        return np.roll(a, (1, -2), (-2, -1))

    zz = encode4(roll(m), roll(q), rule)
    assert np.array_equal(zz, roll(z))
    assert np.max(abs(roll(v) - decode4(zz, roll(r), row, rule))) < 1e-9
    for axis, bit in [(-2, 2), (-1, 1)]:

        def reflect(f, vertex=False, axis=axis):
            return np.roll(np.flip(f, axis), 2 if vertex else 1, axis)

        zz = encode4(reflect(m), reflect(q[np.arange(4) ^ bit]), rule)
        zv = reflect(z, True)
        zv[bit] *= -1
        zv[3] = reflect(z[3])
        assert np.max(abs(zz - zv)) < 1e-9
        assert np.max(abs(reflect(v) - decode4(zz, reflect(r, True), row, rule))) < 1e-9
    # With r=0 all error is leakage. Its independently maximized norm
    # checks both sign conventions and the exact pixel cancellation.
    _, _, actual = optimize(np.zeros_like(r), row, rule)
    assert abs(actual - float(C * leakage(row, *rule[:3])[0])) < 1e-9
    b, a = mask_form(m, q, row, rule)
    t, x = transpose(r, row, rule)
    target = blur(local(m, q, r), row)[0, 0] - v[0, 0]
    gap = max(
        abs(target - s)
        for s in [
            b + np.sum(a * r),
            np.sum(t * m) + np.sum(x * q),
            residual_form(m, q, r, row, rule),
        ]
    )
    assert gap < 1e-9
    # A checkerboard contrast with midpoint chosen to cancel its fourth field.
    # W changes sign at that frequency. This test also detects a wrong K phase.
    y, x = np.indices(m.shape)
    a0, b0, den, _ = rule
    alpha = 4 * (a0 + b0) ** 2 / den
    d = (-1.0) ** (y + x) * (127.5 / (1 + alpha))
    q0 = np.broadcast_to(d * 0.25, (4, N, N))
    assert np.max(abs(encode4(-alpha * d, q0, rule))) < 1e-9
    return gap


if __name__ == "__main__":
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        [
            "bank",
            "sigma",
            "rule",
            "certified_cap",
            "checker_mask",
            "best_initial",
            "best_alternating",
            "peak_raster",
            "identity_gap",
        ]
    )
    for key, rule in [("main", MAIN), ("third", THIRD)]:
        norm = group_bound(*rule[:3], F(rule[3]))[0]
        for family, s, row in spectra():
            gap = check(row, rule)
            if family not in ("fit5p4", "fit5p1"):
                continue
            if family == "fit5p1" and s != 48:
                continue
            vals = test(row, rule)
            cap = float(bound(row, norm, *rule[:3])[0])
            assert max(vals) <= cap + 1e-8
            w.writerow([family, s, key, cap, *vals, gap])
            sys.stdout.flush()
