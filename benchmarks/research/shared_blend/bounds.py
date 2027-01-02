"""Exact arithmetic for the saved HyperBlur filters. Standard library only."""

import csv
import sys
from fractions import Fraction as F
from itertools import pairwise, product
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "scale"))
from banks import DEN, FIT, GAUSSIAN_FIT, bank

C = F(255, 2)
SIDES = (0, 1)
BITS = list(product(SIDES, repeat=2))
S = 32
# P at +/-1,+/-3,+/-5. The first two rows control for using
# ordinary polynomial interpolation rather than the pilot search.
RULES = {"linear": (2, [1]), "cubic": (16, [9, -1]), "quarter": (40, [24, -5, 1])}
# Orbit sums of the radius-five L1 fit on all five four-class filters.
# Quantized to millionths, then adjust the (5,4) orbit to preserve DC.
QUIN = {
    (5, 4): 8199,
    (5, 2): 17794,
    (5, 0): 5539,
    (4, 3): -71608,
    (4, 1): -99460,
    (3, 2): 290531,
    (3, 0): 165458,
    (2, 1): -862999,
    (1, 0): 1546546,
}
assert sum(QUIN.values()) == 1000000


def taps(mode):
    if mode == "quincunx":
        f = {(0, 0): 8000000}
        for i, j in product(range(-5, 6), repeat=2):
            if (i + j) % 2:
                f[i, j] = -QUIN[max(abs(i), abs(j)), min(abs(i), abs(j))] * (
                    1 if i * j else 2
                )
    elif mode == "shared":
        return {}
    else:
        q, nums = RULES[mode]
        axis = {0: q}
        for k, t in enumerate(nums):
            axis[2 * k + 1] = axis[-2 * k - 1] = -t
        f = {(i, j): a * b for i, a in axis.items() for j, b in axis.items()}
    assert sum(f.values()) == 0
    return f


def slots(mode, y, x):
    """Where the mixed coefficient is kept instead of the static coefficient."""
    if mode == "shared":
        return False
    if mode == "quincunx":
        return (y + x) % 2 == 0
    return y % 2 == 0 and x % 2 == 0


def gain(row):
    # Min l1 for the signed two-half checker carrier with sup norm one.
    pairs = [
        (F(x - y, DEN), F(x + y, 2 * DEN)) for x, y in zip(row, row[1:] + [0]) if x + y
    ]
    candidates = {F(0), F(1)} | {b / (a + b) for a, b in pairs}
    return min(sum(max(u * a, (1 - u) * b) for a, b in pairs) for u in candidates)


def coefficients(row, mode, phase):
    """Yield cell, static residual and four nonnegative vertex coefficients.
    For evaluation at output (0,0), all integers with one common denominator.
    """
    y0, x0 = phase
    f = taps(mode)
    q = f.get((0, 0), 1)

    def kept(i, j):
        return slots(mode, i + y0, j + x0)

    def g(i):
        return row[abs(i)] if abs(i) < len(row) else 0

    def h(i, j):
        return 0 if kept(i, j) else q * abs((g(i) - g(i - 1)) * (g(j) - g(j - 1)))

    for y, x in product(range(-16, 17), repeat=2):
        m = 0
        if kept(y, x):
            m = 4 * sum(w * g(y + i) * g(x + j) for (i, j), w in f.items())
        v = tuple(h(y + i, x + j) for i, j in BITS)
        if m or any(v):
            yield y, x, m, v


def joint(row, mode, phase):
    """Exact worst error for arbitrary real-valued input pairs in [0,255]."""
    total = 0
    n = 2 * S
    for _, _, e, v in coefficients(row, mode, phase):
        m = abs(e)
        if m <= min(v):
            total += sum(v) * S * S * n * n // 4
        elif m >= max(v):
            total += m * S * S * n * n
        else:
            a, b, c, d = v
            for y in range(1, n, 2):
                l, r = (n - y) * a + y * c, (n - y) * b + y * d
                total += sum(
                    max(m * n * n, (n - x) * l + x * r) for x in range(1, n, 2)
                )
    denom = 4 * taps(mode).get((0, 0), 1) * DEN**2 * n * n * S * S
    return C * F(total, denom)


def spectra():
    for k, ph in [(5, 4), (5, 1), (4, 4), (7, 4)]:
        for j, row in enumerate(bank(k, phases=ph)):
            s = (FIT if ph == 4 else GAUSSIAN_FIT)[k][0][j]
            yield f"fit{k}p{ph}", s, row


def audit():
    out = []
    for family, s, row in spectra():
        t = F(row[0], DEN)
        assert t <= F(1, 2) and all(a >= b >= 0 for a, b in pairwise(row))
        sym = C * t * t
        lo = C * gain(row) ** 2
        assert lo <= sym and joint(row, "shared", (0, 0)) == sym
        results = {}
        for mode in (*RULES, "quincunx"):
            u = [joint(row, mode, p) for p in BITS]
            assert u[1] == u[2]
            results[mode] = max(u)
        if family == "fit5p4":
            assert results["quarter"] < lo
        out.append(
            [
                family,
                s,
                *[
                    f"{float(v):.9f}"
                    for v in (
                        C / 10,
                        lo,
                        sym,
                        *results.values(),
                        lo - results["quarter"],
                    )
                ],
            ]
        )
    return [
        [
            "family",
            "sigma",
            "local_lower",
            "shift_lower",
            "reflection_optimum",
            *RULES,
            "quincunx",
            "shift_lower_minus_quarter",
        ],
        *out,
    ]


if __name__ == "__main__":
    csv.writer(sys.stdout, lineterminator="\n").writerows(audit())
