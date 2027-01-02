"""Explicit convolutional encoder and bilinear decoder. Arrays are periodic."""

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from model import blur, corners, forward, inverse, local
from scipy.ndimage import correlate1d

from mixbound import BITS, DEN, pairs

MAIN = (4, 9, 256, 0.25)
THIRD = (1, 3, 32, 5 / 16)


def stencil(rule):
    a, b, den, l = rule
    h = np.array([a, -b, b, -a], float)
    k = np.outer(h, h) / den
    costs = np.array(
        [
            1 - l - 4 * l * b * b / den,
            -4 * l * a * b / den,
            -4 * l * a * b / den,
            -4 * l * a * a / den,
        ]
    )
    return k, costs, l


def shifted(x, p):
    return np.roll(x, tuple(-t for t in p), axis=(-2, -1))


def mix(h, k, adjoint=False):
    f = -1 if adjoint else 1
    return sum(
        k[i, j] * shifted(h, ((i - 1) * f, (j - 1) * f)) for i, j in np.ndindex(4, 4)
    )


def encode4(m, q, rule=MAIN):
    s, x, y, h = forward(q)
    return np.stack([s, x, y, m + mix(h, stencil(rule)[0])])


def offset(p):
    y, x = BITS[p]
    return 2 * y - 1, 2 * x - 1


def predict(z, rule=MAIN):
    # The estimated four coefficients per group share one correction.
    _, u, l = stencil(rule)
    q0 = inverse([*z[:3], np.zeros_like(z[3])])
    common = l * z[3] + (1 - l) * q0.sum(0)
    for p in range(4):
        for j in range(4):
            common -= u[3 ^ p ^ j] * shifted(q0[j], offset(p))
    return common[None] / 4 - q0


def weights(row):
    d, p = pairs(row)
    a = np.array(p) / (2 * DEN)
    return [(-1.0) ** j * a * np.sign(d[j : j + len(a)]) for j in (0, 1)]


def decode4(z, r, row, rule=MAIN):
    # Only the four retained arrays, the mask, kernel and fixed constants.
    # Offset j of a group receives sign(d[i+j]) times corner parity.
    w = weights(row)
    out = blur(local(z[3], inverse([*z[:3], np.zeros_like(z[3])]), r), row)
    for b, (i, j), v in zip(predict(z, rule), BITS, corners(r)):
        out += correlate1d(
            correlate1d(b * v, w[j], axis=1, mode="wrap"), w[i], axis=0, mode="wrap"
        )
    return out


def origin_weights(row, n):
    g = np.array(row[:0:-1] + row) / DEN
    w = weights(row)

    def place(a):
        return np.roll(np.pad(a, (0, n - len(a))), -11)

    return np.outer(place(g), place(g)), np.stack(
        [np.outer(place(w[i]), place(w[j])) for i, j in BITS]
    )


def mask_form(m, q, row, rule=MAIN):
    # Residual at one output as b + dot(a,r). Square grids for attacks.
    g, w = origin_weights(row, m.shape[0])
    z = encode4(m, q, rule)
    d = g * (q - inverse([*z[:3], np.zeros_like(z[3])])) - w * predict(z, rule)
    return np.sum(g * (m - z[3])), sum(np.roll(x, p, (0, 1)) for x, p in zip(d, BITS))


def transpose(r, row, rule=MAIN):
    # Weights of M and of Q for the same residual, given a mask.
    g, w = origin_weights(row, r.shape[0])
    k, u, l = stencil(rule)
    gamma = corners(r)
    b = w * gamma
    t = b.sum(0) / 4
    dz = g + l * t
    q0 = (1 - l) * t - b + g * gamma
    for p in range(4):
        for j in range(4):
            q0[j] -= u[3 ^ p ^ j] * np.roll(t, offset(p), (0, 1))
    a = forward(q0)
    a[3] = 4 * mix(dz, k, True)
    return g - dz, g * gamma - inverse(a)


def residual_form(m, q, r, row, rule=MAIN):
    # Independent expansion with direct local support as in the bound.
    k, u, l = stencil(rule)
    h = forward(q)[3]
    leak = -mix(h, k)
    d, p = pairs(row)
    g, w = origin_weights(row, len(r))
    a = np.roll(np.pad(np.array(p) / (2 * DEN), (0, len(r) - len(p))), -11)
    beta = np.sign(w) * corners(r)
    av = beta.mean(0)
    v = np.sum((beta - (1 - l) * av) * q, 0) - l * av * m
    for i in range(4):
        for j in range(4):
            v += av * u[3 ^ i ^ j] * shifted(q[j], offset(i))
    rem = np.array(list(map(abs, d))) / DEN
    used = (np.r_[0, p] + np.r_[p, 0]) / (2 * DEN)
    e = np.sign(d)
    delta = (np.outer(rem, rem) - np.outer(used, used)) * np.outer(e, e) / 4
    delta = np.roll(np.pad(delta, (0, len(r) - 24)), (-11, -11), (0, 1))
    return np.sum(g * leak + v * np.outer(a, a) + delta * r * h)
