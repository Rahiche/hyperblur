"""Independent checks of the lower-bound test patterns and mask expectation.
These numerical checks cannot establish the topological statements."""

import numpy as np
from scipy.linalg import hadamard

from bounds import DEN, S, bank, gain
from codec import energy
from model import C, blur, corners, direct, moments


def verify():
    n = 32
    rng = np.random.default_rng(190119)
    a, b = rng.uniform(0, 255, (2, n * S, n * S))
    m, q = moments(a, b)
    # Orthogonal masks plus their negatives exactly integrate every degree-two
    # polynomial of the signs under the fair iid distribution.
    rs = hadamard(n * n, dtype=np.int8).reshape(n * n, n, n)
    v = np.einsum("itxy,ixy->txy", np.stack([corners(r) for r in rs], axis=1), q)
    norms = []
    for row in bank(5):
        z = blur(v, row)
        u = blur(m, row)
        norms.append((np.mean((z + u) ** 2) + np.mean((z - u) ** 2)) / 2)
    actual = np.mean(norms)
    assert abs(actual - energy(m, q)) < 1e-9
    print("Paired orthogonal masks", actual, energy(m, q))
    y, x = np.indices((n * S, n * S))
    p = (-1.0) ** (y // S + x // S)
    for row in bank(5):
        g = np.array(row[:0:-1] + row) / DEN
        # Independently form the complete signed response for the two halves.
        # In each half the weights are 3/4,1/4 in some order.
        L = (
            np.outer(np.r_[g, 0.0], [0.75, 0.25])
            - np.outer(np.r_[0.0, g], [0.25, 0.75])
        ) / 2
        trials = [np.array([1, 1]), np.array([1, -1])]
        for w in L:
            if np.any(w):
                trials.append(np.array([-w[1], w[0]]) / abs(w).max())
        lower = min(abs(L @ t).sum() for t in trials)
        assert abs(lower - float(gain(row))) < 1e-12
        ty, tx = np.indices((n, n))
        g0 = np.pad(g, (0, n - len(g)))
        g0 = np.roll(g0, -11)
        values = []
        for i, j in [(0, 0), (1, 0), (0, 1), (1, 1)]:
            sig = p * (-1.0) ** (i * (y % S >= S / 2) + j * (x % S >= S / 2))

            # Direct pixel response. Select the maximizing vertex signs via
            # analytic 1D sum/difference kernels, without gathering shares.
            def axis(odd, g0=g0):
                return g0 + (1 if odd else -1) * np.roll(g0, 1)

            r = (-1.0) ** (ty + tx) * np.where(
                np.outer(axis(i), axis(j)) >= 0, 1.0, -1.0
            )
            z = direct(C - C * sig, C + C * sig, r) - C
            u = abs(blur(z, row)[0, 0])
            assert abs(u - C * (row[0] / DEN) ** (2 - i - j) * 0.5 ** (i + j)) < 1e-10
            values.append(float(u))
        print("Shift bound and four responses", C * lower**2, *values)


if __name__ == "__main__":
    verify()
