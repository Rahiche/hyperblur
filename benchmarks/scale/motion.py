"""Exact worst-case motion checks for dense, interior, ideal reconstruction.

With nearest 8-bit mixing, each weight transition is 1/255 of the adjacent
kernel distance. For translations, spatial bilinear interpolation is
separable at each stored knot. After summing the unchanged perpendicular
axis, horizontal motion reduces to a comparison of two 1D responses. TV
is convex in the blend, so a worst case is attained at a stored knot.
"""

from fractions import Fraction
from itertools import pairwise

from banks import DEN, FIT, bank
from certificate import distance, product

S = 32


def row(taps, x):
    # Output pixel x has center x+.5. Box j spans [32j,32j+32), with
    # sample center at 32j+16. Include a zero tail on each side.
    j, r = divmod(2 * x + 1 - S, 2 * S)

    def tap(i):
        return taps[abs(i)] if abs(i) < len(taps) else 0

    values = [(2 * S - r) * tap(i - j) + r * tap(i - j - 1) for i in range(-14, 15)]
    assert sum(values) == 2 * S * DEN and values[0] == values[-1] == 0
    return values


def translation(taps, step, track):
    # Source translated right by step. Match output coordinates by
    # evaluating at x+step, or keep x fixed for a stationary observer.
    assert 0 <= step <= S
    worst = 0
    for x in range(S):
        a = row(taps, x)
        b = row(taps, x + step if track else x)
        # In cell i, the final step source pixels enter cell i+1.
        d = sum(
            (S - step) * abs(u - v) + step * abs(u - w) for u, v, w in zip(a, b, b[1:])
        )
        worst = max(worst, d)
    return Fraction(255 * worst, 2 * (2 * S * DEN) * S)


def jump(a, b):
    # TV of product kernels (units 0..255) divided by 255 blend steps.
    return Fraction(distance(product(a), product(b)), 2 * DEN * DEN * 255)


def check(n, phases):
    levels = bank(n, phases=phases)
    j = max(jump(a, b) for a, b in pairwise(levels))
    m = max(translation(t, 1, True) for t in levels)
    fixed = max(translation(t, 1, False) for t in levels)
    assert 0 < j < Fraction(1, 4)
    for t in levels:
        assert translation(t, S, True) == 0
        assert translation(t, 1, False) == Fraction(
            255 * ((2 * S - 1) * t[0] + t[1]), 2 * S * S * DEN
        )
    print(
        f"{phases} class(es), {n} levels, step {float(j):.5f}, fixed {float(fixed):.5f}, tracked {float(m):.5f}"
    )
    return j, fixed, m


if __name__ == "__main__":
    for phases in [4, 1]:
        for n in FIT:
            check(n, phases)
