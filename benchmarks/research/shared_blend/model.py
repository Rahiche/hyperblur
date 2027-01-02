"""Scalar fields in code units. Periodic boundaries on an even cell lattice.
The mask r is twice opacity minus one. The inputs are pixel arrays."""

import numpy as np
from scipy.ndimage import convolve1d

from bounds import BITS, DEN, S, taps

C = 127.5
W = np.array([[(-1) ** (a * i + b * j) for i, j in BITS] for a, b in BITS])
t = (np.arange(S) + 0.5) / S
phi = np.array([np.outer(t if i else 1 - t, t if j else 1 - t) for i, j in BITS])
assert np.array_equal(phi.sum(0), np.ones((S, S)))


def blocks(v):
    y, x = v.shape
    return v.reshape(y // S, S, x // S, S).transpose(0, 2, 1, 3)


def pixels(v):
    y, x = v.shape[:2]
    return v.transpose(0, 2, 1, 3).reshape(y * S, x * S)


def corners(r):
    return np.array([np.roll(r, (-i, -j), (0, 1)) for i, j in BITS])


def direct(a, b, r):
    # Independent two-stage interpolation on the pixel raster.
    z = r
    for dim in (0, 1):
        n = z.shape[dim]
        u = t.reshape((-1, 1) if dim == 0 else (1, -1))
        left = np.repeat(z, S, axis=dim)
        u = np.tile(u, (n, 1) if dim == 0 else (1, n))
        z = left + u * (np.roll(left, -S, axis=dim) - left)
    return blocks(a + (b - a) * (0.5 + 0.5 * z)).mean((2, 3))


def moments(a, b):
    base = blocks(0.5 * (a + b) - C).mean((2, 3))
    q = np.einsum("xyij,kij->kxy", blocks(0.5 * (b - a)), phi) / S**2
    return base, q


def hadamard(q):
    return np.einsum("ij,jyx->iyx", W, q)


def local(base, q, r):
    return C + base + (corners(r) * q).sum(0)


def forward(q):
    return hadamard(np.array([np.roll(v, p, (0, 1)) for p, v in zip(BITS, q)]))


def inverse(v):
    return np.array(
        [np.roll(z, (-i, -j), (0, 1)) for (i, j), z in zip(BITS, hadamard(v) / 4)]
    )


def mixed(mode, shape):
    y, x = np.indices(shape)
    if mode == "shared":
        return np.zeros(shape, bool)
    if mode == "quincunx":
        return (x + y) % 2 == 0
    return (x % 2 == 0) & (y % 2 == 0)


def encode(base, q, mode):
    v = forward(q)
    f = taps(mode)
    slot = mixed(mode, base.shape)
    # Each displaced base sample is distributed to other positions.
    z = np.where(slot, base, 0)
    b = base.copy()
    for p, w in f.items():
        b -= np.roll(z, p, (0, 1)) * (w / f[0, 0])
    assert np.max(np.abs(b[slot]), initial=0) < 1e-9
    return np.array([*v[:3], np.where(slot, v[3], b)])


def decode(z, mode):
    slot = mixed(mode, z[0].shape)
    return np.where(slot, 0, z[3]), inverse([*z[:3], np.where(slot, z[3], 0)])


def blur(v, row):
    g = np.array(row[:0:-1] + row) / DEN
    return convolve1d(convolve1d(v, g, axis=-1, mode="wrap"), g, axis=-2, mode="wrap")
