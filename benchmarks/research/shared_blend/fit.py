"""Exploratory fitting, not needed for the certificates. The final rational
values in bounds.py are the tested objects, independent of the solver."""

from itertools import product

import numpy as np
from scipy import sparse
from scipy.optimize import linprog

from bounds import DEN, QUIN, bank


def solve(rows):
    a, b = map(np.concatenate, zip(*rows))
    n, k = a.shape
    eye = sparse.eye(n)
    lhs = sparse.bmat([[a, -eye], [-a, -eye]], format="csr")
    result = linprog(
        [0] * k + [1] * n,
        A_ub=lhs,
        b_ub=np.r_[b, -b],
        A_eq=[np.r_[np.ones(k), np.zeros(n)]],
        b_eq=[1],
        bounds=(None, None),
        method="highs",
    )
    assert result.success
    return result.x[:k]


def groups(radius):
    orbits = {}
    for i, j in product(range(-radius, radius + 1), repeat=2):
        if (i + j) % 2:
            key = tuple(sorted((abs(i), abs(j)), reverse=True))
            orbits.setdefault(key, []).append((i, j))
    return orbits


def columns(g, orbits):
    return np.stack(
        [
            np.mean(
                [np.roll(g, p, tuple(range(g.ndim))) for p in group], axis=0
            ).ravel()
            for group in orbits.values()
        ],
        axis=1,
    ), g.ravel()


if __name__ == "__main__":
    gs = [np.pad(np.array(t[:0:-1] + t) / DEN, (10, 11)) for t in bank(5)]
    axis = {k: [(k,), (-k,)] for k in [1, 3, 5]}
    print("One-axis orbit sums:", solve([columns(g, axis) for g in gs]))
    for radius in (1, 3, 5):
        orbits = groups(radius)
        w = solve([columns(np.outer(g, g), orbits) for g in gs])
        print("Quincunx", radius, {k: float(x) for k, x in zip(orbits, w)})
        if radius == 5:
            print(
                "Max change in stored sums",
                max(abs(QUIN[k] / 1e6 - x) for k, x in zip(orbits, w)),
            )
