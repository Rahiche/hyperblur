"""Exploratory scalar-vertex LP and a group search. No certificate uses these fits."""

import numpy as np
from scipy import sparse
from scipy.optimize import differential_evolution, linprog, minimize
from scipy.signal import convolve2d as cv

from mixbound import DEN, spectra

row = next(spectra())[2]
g = np.array(row[:0:-1] + row) / DEN
G = np.outer(g, g)
t = g[11] ** 2


def optimal(K, n=6, sub=4):
    u = (np.arange(sub) + 0.5) / sub
    phi = np.stack([np.outer(i, j).ravel() for i in (1 - u, u) for j in (1 - u, u)], 1)
    P = sparse.kron(sparse.eye(n * n), phi)
    m, k = P.shape
    I = sparse.eye(m)
    # The point-oriented estimator optimizes signed L, allowing arbitrary use of SXY
    eq = np.zeros(((n + 1) ** 2, k + n * n))
    for i, j in np.ndindex((n, n)):
        for p, q in np.ndindex((2, 2)):
            eq[(i + p) * (n + 1) + j + q, 4 * (i * n + j) + 2 * p + q] = (-1) ** (
                p + q
            ) / 4
        for p, q in np.ndindex(K.shape):
            a, b = i + p - len(K) // 2 + 1, j + q - len(K) // 2 + 1
            if min(a, b) >= 0 and max(a, b) <= n:
                eq[a * (n + 1) + b, k + i * n + j] = K[p, q]
    bnd = [(None, None)] * k + [
        (None, None) if min(i, j, n - 1 - i, n - 1 - j) >= len(K) // 2 - 1 else (0, 0)
        for i, j in np.ndindex((n, n))
    ]
    B = sparse.kron(sparse.eye(n * n), np.ones((sub**2, 1)))
    U = sparse.bmat(
        [[P, None, -I], [-P, None, -I], [None, B, -I], [None, -B, -I]], format="csr"
    )
    b = np.zeros(len(eq))
    b[len(b) // 2] = 1
    sol = linprog(
        np.r_[np.zeros(k + n * n), np.ones(m) / sub**2],
        A_ub=U,
        b_ub=np.zeros(4 * m),
        A_eq=sparse.hstack([eq, sparse.csr_matrix((len(eq), m))]),
        b_eq=b,
        bounds=bnd + [(0, None)] * m,
        method="highs",
    )
    assert sol.success
    return sol.fun, sol.x[:k].reshape(n, n, 4), sol.x[k : k + n * n].reshape(n, n)


def pilot():
    print("length, gain, point residual, leakage, total (normalized)")
    for x in ([1, -1], [1, -3, 3, -1], [1, -5, 10, -10, 5, -1]):
        h = np.outer(x, x).astype(float)
        h /= abs(h).sum()
        for a in (0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0):
            K = h * a
            q, _r, _L = optimal(K, n=6)
            leak = abs(cv(G, K)).sum() / t
            print(len(x), a, round(q, 5), round(leak, 5), round(q + leak, 5))


u = (np.arange(32) + 0.5) / 32
phi = np.stack([np.outer(y, x) for y in (1 - u, u) for x in (1 - u, u)])


def loss(theta, pr=False, coarse=False):
    a, alpha, l = theta
    z = l * alpha / (1 + a) ** 2
    A = 1 - l - a * a * z
    h = np.array([1, -a, a, -1]) / (2 * (1 + a))
    n = 4 * np.mean(abs(-z * (phi[0] + a * phi[1] + a * phi[2]) + A * phi[3]))
    beta = 1 - 2 * phi[0]
    r = np.mean(np.maximum(abs(beta - 0.5 * (1 - l)), l * 0.5)) + n * 0.5
    w = np.pad(np.convolve(g, h), 1)
    s = abs(np.outer(1 - u, w[:-1]) - np.outer(u, w[1:])).mean(0).sum() ** 2 * alpha / t
    if coarse:
        s = abs(w).sum() ** 2 * alpha / t
    b = max(l + n, r, 0.5) + s
    if pr:
        print(theta, l + n, r, s, b, b * t * 127.5)
    return b


if __name__ == "__main__":
    pilot()
    print("group search: [ratio, gain, lambda], uniform, odd, leak, total, codes")
    for x in ([3, 1.5, 0.375], [2.4, 2, 0.33], [2, 1, 0.4], [3, 1.75, 0.34]):
        result = minimize(loss, x, args=(False, True), method="Nelder-Mead")
        loss(result.x, True, True)
    print("post hoc relaxed search with exact leakage, one kernel per line")
    for f, s, row in list(spectra())[:6]:
        g = np.array(row[:0:-1] + row) / DEN
        t = g[11] ** 2
        result = differential_evolution(
            loss, [(0.2, 8), (0.5, 8), (0.1, 0.6)], seed=17, tol=1e-8
        )
        print(f, s)
        loss(result.x, True)
