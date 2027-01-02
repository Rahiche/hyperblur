"""Reproduce the numerical search. The separate integer proofs use frozen tables."""

import argparse

import numpy as np
from scipy.optimize import minimize

x = np.arange(-11, 12)
cls = (x[:, None] % 4 == x[None, :] % 4).astype("f8")


def weights(s, beta=0, phases=4):
    v = (np.array(s).reshape(-1, 1) / 32) ** 2 - 0.25
    u = x**2 / v
    lo = -np.ones_like(v)
    hi = 3 * np.ones_like(v)
    for j in range(51):
        a = (lo + hi) * 0.5
        raw = np.exp(-a * u - beta * u**2)
        w = raw / (4 * (raw @ cls) if phases == 4 else raw.sum(axis=1, keepdims=True))
        check = (w @ x**2)[:, None] > v
        lo = np.where(check, a, lo)
        hi = np.where(check, hi, a)
    return w


def full(s, beta=0, phases=4):
    w = weights(s, beta, phases)
    return w[:, :, None] * w[:, None, :]


def optimize(n, b, cap, phases=4):
    sb = np.geomspace(48, 104, n)

    # constrain intervals max errors near endpoints and in each adjacent gap
    def errors(y):
        s = np.r_[48, sb[1:-1] + y[1 : n - 1], 104]
        v = y[n - 1 :] * b
        k = full(s, v[:, None], phases)
        ea = np.abs(k - full(s, phases=phases)).sum((1, 2)) * 127.5
        a = np.linspace(0.37, 0.62, 12)[:, None]
        widths = s[:-1][None, :] ** 2 * (1 - a) + s[1:][None, :] ** 2 * a
        ks = full(np.sqrt(widths), phases=phases).reshape(len(a), n - 1, 23, 23)
        e2 = 127.5 * np.abs(ks - (k[:-1] + a[:, :, None, None] * (k[1:] - k[:-1]))).sum(
            (2, 3)
        )
        return np.r_[ea, e2.flatten()]

    y = np.r_[1.0, np.zeros(n - 2), np.ones(n)]
    print("before", n, errors(y).max(), flush=True)
    r = minimize(
        lambda y: y[0],
        y,
        method="SLSQP",
        constraints={"type": "ineq", "fun": lambda y: y[0] - errors(y)},
        bounds=[(0.1, 5)] + [(-2, 2)] * (n - 2) + [(0.01, cap)] * n,
        options={"maxiter": 55, "ftol": 0.000001},
    )
    y = r.x
    s = np.r_[48, sb[1:-1] + y[1 : n - 1], 104]
    v = y[n - 1 :] * b
    assert r.success, r.message
    print(n, r.fun, s.round(6).tolist(), v.round(8).tolist(), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--gaussian", action="store_true")
    phases = 1 if parser.parse_args().gaussian else 4
    for args in [(4, 0.00818, 6), (5, 0.004729, 2), (7, 0.002202, 6)]:
        optimize(*args, phases=phases)
