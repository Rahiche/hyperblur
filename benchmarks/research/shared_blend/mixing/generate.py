"""Optional numerical witness generator. local.py checks every entry exactly."""

import json
from fractions import Fraction as F

import numpy as np
from scipy import sparse
from scipy.optimize import linprog

from local import edge, objective, rays


def solve(r, n):
    u = (np.arange(n) + 0.5) / n
    phi = np.stack([np.outer(y, x).ravel() for y in (1 - u, u) for x in (1 - u, u)], 1)
    a = np.c_[np.zeros(n * n), phi]
    b = np.zeros_like(a)
    b[:, 0] = 1
    I = sparse.eye(n * n)
    p = sparse.vstack([sparse.hstack([mat, -I]) for mat in [a, -a, b, -b]])
    z = linprog(
        np.r_[np.zeros(5), np.ones(n * n) / n**2],
        A_ub=p,
        b_ub=np.zeros(4 * n * n),
        A_eq=[np.r_[r, np.zeros(n * n)]],
        b_eq=[1],
        bounds=(None, None),
        method="highs",
    )
    assert z.success
    w = -z.ineqlin.marginals.reshape(4, n * n) * n * n
    return z.fun, [
        [str(F(float(y)).limit_denominator(10**6)) for y in (m, d)]
        for m, d in zip(w[2] - w[3], w[0] - w[1])
    ]


def build():
    w = {}
    for n in (2, 32):
        w[n] = {}
        A, _v, _t = edge(n)
        for idx, r in enumerate(rays() + [(4, -3, 1, 1, 1)]):
            for m in [2, 4, 8, 16, 32]:
                if m > n:
                    break
                rad, vals = solve(r, m)
                if idx == 22:
                    ok = 4 * rad >= float((2 * A) ** 2) - 1e-9
                else:
                    ok = rad * float(objective(r, n)) >= float(2 * A / 3) - 1e-9
                if ok:
                    w[n][idx] = [m, vals]
                    break
        assert len(w[n]) == 23
    print(json.dumps(w, separators=(",", ":")))


if __name__ == "__main__":
    build()
