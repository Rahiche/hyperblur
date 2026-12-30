"""Continuous total-variation certificate with integer bounds, no external libs."""

from bisect import bisect_right
from functools import lru_cache
from itertools import pairwise

from banks import DEN, FIT, OFFSETS, bank, moment

# Marginal probabilities are rounded down with error <1/Q each. All products,
# interpolation and comparisons after this step use exact integer arithmetic.
Q = 1 << 44
MULT = Q // DEN
NORM = 2 * Q * Q
E = 255 * 23 * Q * 2  # upper bound on scaled distance from each rounded 2D table
MAX_V_ERROR = sum(i * i for i in OFFSETS)
PAIRS = [
    (i, j, (1 if not j else 2) * (1 if not i else 2) * (1 if i == j else 2))
    for i in range(12)
    for j in range(i + 1)
]


def product(w):
    return tuple(w[i] * w[j] * m for i, j, m in PAIRS)


def distance(a, b):
    return 255 * sum(abs(x - y) for x, y in zip(a, b))


@lru_cache(maxsize=512)
def reference(p, depth):
    # x=p/2^depth=exp(-lambda). The common denominator cancels.
    r = [p ** (i * i) << (depth * (121 - i * i)) for i in range(12)]
    z = [4 * sum(r[abs(j)] for j in OFFSETS if j % 4 == k) for k in range(4)]
    w = [Q * t // z[i % 4] for i, t in enumerate(r)]
    return moment(w), product(w)


def ceildiv(a, b):
    return (a + b - 1) // b


def certify(levels, limit, kind="fit"):
    w = bank(levels, kind)
    knots = [moment(n) * MULT for n in w]
    assert all(a < b for a, b in pairwise(knots))
    assert knots[0] == 2 * Q and knots[-1] == 165 * Q // 16
    kernels = [product([t * MULT for t in n]) for n in w]
    gaps = [distance(a, b) for a, b in pairwise(kernels)]
    # Global Lipschitz bound per unit Q^-1 in variance. Rounding to the
    # nearest 8-bit mix adds at most 1/510 of one full segment's distance.
    slope = max(ceildiv(d, b - a) for d, (a, b) in zip(gaps, pairwise(knots)))
    alpha = ceildiv(max(gaps), 510)

    def err(v, k):
        i = max(0, min(len(w) - 2, bisect_right(knots, v) - 1))
        a, b = knots[i : i + 2]
        k0, k1 = kernels[i : i + 2]
        d = sum(
            abs((b - v) * u + (v - a) * z - (b - a) * r) for u, z, r in zip(k0, k1, k)
        )
        return ceildiv(255 * d, b - a)

    lo = reference(1, 1)
    hi = reference(1, 0)
    assert lo[0] + MAX_V_ERROR < knots[0] and hi[0] > knots[-1]

    def visit(p, depth, left, right):
        low, lk = left
        high, hk = right
        start = max(knots[0], low)
        end = min(knots[-1], high + MAX_V_ERROR)
        if end < start:
            return 0, 0
        # Triangle inequality relative to the exact left reference K(x0)
        # and interpolant G(start). K(x) is within TV(K(x0),K(x1))
        # for every interior x by conditional monotone likelihood ratio.
        bound = (
            err(start, lk) + distance(lk, hk) + 3 * E + slope * (end - start) + alpha
        )
        if bound <= limit * NORM:
            return 1, bound
        assert depth < 24, (levels, p, depth, bound / NORM)
        mid = reference(2 * p + 1, depth + 1)
        n, a = visit(2 * p, depth + 1, left, mid)
        m, b = visit(2 * p + 1, depth + 1, mid, right)
        return n + m, max(a, b)

    pieces, bound = visit(1, 1, lo, hi)
    print(
        f"{kind}{levels}, {pieces} intervals, upper bound {bound / NORM:.6f} codes including weight rounding"
    )
    assert 0 < bound <= limit * NORM


if __name__ == "__main__":
    for n, limit in zip(sorted(FIT), [4, 2, 1], strict=True):
        certify(n, limit)
    for n, limit in [(5, 4), (7, 2), (9, 1)]:
        certify(n, limit, "log")
