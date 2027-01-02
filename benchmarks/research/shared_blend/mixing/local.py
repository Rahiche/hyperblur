"""Local antipodal obstruction and a matching two-cell linear decoder.
Verification uses only the Python standard library and the saved witnesses."""

import csv
import json
import sys
from fractions import Fraction as F
from itertools import combinations, permutations, product
from math import gcd, prod
from pathlib import Path

HERE = Path(__file__).resolve().parent
SIGNS = list(product((-1, 1), repeat=4))
ORBITS = [[0, 15], [3, 5, 10, 12], [6, 9], [1, 2, 4, 7, 8, 11, 13, 14]]
PROBS = {2: [F(1, 9), F(4, 9), F(4, 9), 0], 32: [0, F(1, 6), F(1, 3), F(1, 2)]}


def dot(a, b):
    return sum(x * y for x, y in zip(a, b, strict=True))


def objective(r, n):
    val = [abs(dot(r, (1, *s))) for s in SIGNS]
    return sum(
        p * F(sum(val[i] for i in group), len(group))
        for p, group in zip(PROBS[n], ORBITS)
    )


def normalize(v):
    t, *q = v
    group = []
    for _ in range(4):
        group.extend([q, [q[1], q[0], q[3], q[2]]])
        q = [q[2], q[0], q[3], q[1]]
    return min((abs(t), *(sign * x for x in p)) for p in group for sign in (-1, 1))


def determinant(m):
    return sum(
        prod(m[i][p[i]] for i in range(4))
        * (-1) ** sum(p[i] > p[j] for i, j in combinations(range(4), 2))
        for p in permutations(range(4))
    )


def rays():
    out = set()
    for ss in combinations(SIGNS, 4):
        m = [(1, *s) for s in ss]
        v = [(-1) ** i * determinant([s[:i] + s[i + 1 :] for s in m]) for i in range(5)]
        z = gcd(*v)
        if z:
            assert all(dot(w, v) == 0 for w in m)
            r = normalize([a // z for a in v])
            for n in (2, 32):
                assert objective(r, n) == objective([a // z for a in v], n)
            out.add(r)
    assert len(out) == 22
    return sorted(out)


def edge(n):
    # Choose threshold at the straddling row and adjust that row to
    # annihilate the response on the far edge exactly.
    u = [F(2 * i + 1, 2 * n) for i in range(n)]
    t = next(j for j in range(n) if sum(u[: j + 1]) >= sum(u) / 2)
    v = [1 if j < t else -1 if j > t else F(0) for j in range(n)]
    v[t] = -dot(u, v) / u[t]
    assert abs(v[t]) <= 1 and dot(u, v) == 0
    A = F(sum(v), 2 * n)
    assert sum(abs(1 - y / u[t]) for y in u) == 2 * A * n
    assert sum(abs(1 - 2 * x) for x in u) == F(n, 2)
    return A, v, u[t]


def moments(n, values):
    # Each witness uses n x n constant subblocks, n divides the source size.
    assert 32 % n == 0 and len(values) == n * n
    w = [F(0)] * 5
    for i, (m, d) in enumerate(values):
        assert abs(m) + abs(d) <= 1
        y, x = (F(2 * u + 1, 2 * n) for u in divmod(i, n))
        w[0] += m
        for j, p in enumerate(((1 - y) * (1 - x), (1 - y) * x, y * (1 - x), y * x), 1):
            w[j] += p * d
    return [z / (n * n) for z in w]


def edge_check(n):
    A, v, t = edge(n)
    # Explicit linear predictors. Each row describes Q minus prediction.
    k = 1 / t - 1
    rows = [(1, 1, -k, -k), (1, -1, -k, k), (1, -k, -k, k * k)]
    target = [2 * A, A, (2 * A) ** 2]
    for w, b in zip(rows, target, strict=True):
        norm = F(0)
        for i, j in product(range(n), repeat=2):
            y, x = F(2 * i + 1, 2 * n), F(2 * j + 1, 2 * n)
            norm += abs(dot(w, ((1 - y) * (1 - x), (1 - y) * x, y * (1 - x), y * x)))
        assert norm == n * n * b
    for anti in [False, True]:
        y = moments(
            n,
            [
                (F(0), v[i] * (-1 if anti and j >= n // 2 else 1))
                for i, j in product(range(n), repeat=2)
            ],
        )
        assert y == ([0, A / 2, -A / 2, 0, 0] if anti else [0, A, A, 0, 0])
    for x, y in product([-1, 1], repeat=2):
        assert (A * abs(x + y) + A * abs(x - y)) / 3 == 2 * A / 3
    print(
        n,
        "threshold",
        t,
        "edge radii",
        A,
        A / 2,
        "minimax codes",
        85 * A,
        float(85 * A),
        file=sys.stderr,
    )


def witness(n, r, key, all_wit):
    grid, values = all_wit[str(n)][str(key)]
    assert n % grid == 0
    y = moments(grid, [(F(a), F(b)) for a, b in values])
    rad = next(x / k for x, k in zip(y, r) if k)
    assert rad > 0 and y == [rad * k for k in r], (n, key, y)
    return rad


def identical_check(n, rlist, all_wit):
    A, v, t = edge(n)
    B = (2 * A) ** 2
    corner = moments(n, [(F(0), x * y) for x, y in product(v, repeat=2)])
    assert corner == [0, B, 0, 0, 0]
    # The dual hat product gives the same norm.
    weights = [1 - F(2 * i + 1, 2 * n) / t for i in range(n)]
    assert sum(abs(a * b) for a, b in product(weights, repeat=2)) == B * n * n
    # |t|+|Wq_0| <= 1 and |Wq_i| <= 1 for i=1,2,3.
    W = [[(-1) ** ((i & j).bit_count()) for i in range(4)] for j in range(4)]
    directions = set()
    for m, c in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        for signs in product((-1, 1), repeat=3):
            q = [F(dot(w, (c, *signs)), 4) for w in W]
            directions.add(normalize((m, *q)))
    odd = (0, -1, -1, -1, 1)
    mix = (4, -3, 1, 1, 1)
    assert directions == {
        (0, -1, 0, 0, 0),
        tuple(F(x, 2) for x in odd),
        tuple(F(x, 4) for x in mix),
    }
    assert 2 * witness(n, odd, rlist.index(odd), all_wit) >= B
    assert 4 * witness(n, mix, 22, all_wit) >= B
    print(
        n,
        "identical encoder minimax",
        B * F(255, 2),
        float(B * F(255, 2)),
        file=sys.stderr,
    )


def main():
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        ["model", "orbit", "ray", "grid", "radius_proved", "expected_unit", "codes"]
    )
    all_wit = json.loads((HERE / "witnesses.json").read_text())
    rlist = rays()
    for n in (2, 32):
        A, _v, _t = edge(n)
        edge_check(n)
        identical_check(n, rlist, all_wit)
        scores = []
        for idx, r in enumerate(rlist):
            rad = witness(n, r, idx, all_wit)
            grid = all_wit[str(n)][str(idx)][0]
            obj = objective(r, n)
            scores.append(rad * obj)
            assert scores[-1] >= 2 * A / 3, (n, idx, scores[-1])
            out.writerow(
                [
                    n,
                    idx,
                    " ".join(map(str, r)),
                    grid,
                    rad,
                    obj,
                    float(rad * obj * F(255, 2)),
                ]
            )
        assert min(scores) == 2 * A / 3


if __name__ == "__main__":
    main()
