"""Exact algebra for the real-valued, boundary-free analysis/synthesis pair."""

import math
from fractions import Fraction as Q


def conv(a, b):
    x = {}
    for i, u in a.items():
        for j, v in b.items():
            x[i + j] = x.get(i + j, Q(0)) + u * v
    return {i: q for i, q in x.items() if q}


def dil(a, s):
    return {i * s: v for i, v in a.items()}


def seq(x, origin=0, den=None):
    return {
        i + origin: Q(v, sum(x) if den is None else den) for i, v in enumerate(x) if v
    }


def power(a, n):
    out = {0: Q(1)}
    for _ in range(n):
        out = conv(out, a)
    return out


def analysis(mode):
    if mode >= 200:
        # Direct triangular splat. Coalesce groups of four adjacent pixels in 200.
        step = 4 if mode == 200 else 1
        n = 16 // step
        weights = [2 * k + 1 for k in range(n) for i in range(step)]
        return seq(weights + weights[::-1], -8)
    smooth = mode >= 100
    order = (mode % 100 or 35) // 10
    rect = seq([1] * 4)
    first = conv(power(rect, 2), seq([1, 1], -2)) if smooth else rect
    middle = power(rect, order)
    if order == 2:
        middle = conv(middle, seq([1, 1]))
    offset = 2 - len(middle) // 2
    middle = {i + offset: v for i, v in middle.items()}
    if order in [3, 5]:
        # Independent dyadic cascade. Two filters reduce by 2 apiece.
        phase = seq([math.comb(order, i) for i in range(order + 1)], (1 - order) // 2)
        assert conv(phase, dil(phase, 2)) == middle
    if order == 3:
        assert middle == seq([1, 3, 6, 10, 12, 12, 10, 6, 3, 1], -3)
    if order == 5:
        assert middle == seq(
            [1, 5, 15, 35, 65, 101, 135, 155, 155, 135, 101, 65, 35, 15, 5, 1], -6
        )
    return conv(first, dil(middle, 4))


def synthesis(mode):
    order = 2 if mode >= 200 else (mode % 100 or 35) % 10
    if order == 5:
        # Derive weights by exact interpolation at 1/4 rather than copying code.
        a = {
            j: math.prod((Q(1, 4) - k) / (j - k) for k in range(-2, 4) if k != j)
            for j in range(-2, 4)
        }
        assert a == seq([77, -693, 6930, 2310, -495, 63], -2)
    elif order == 2:

        def cubic(t):
            t = abs(t)
            return (4 - 6 * t * t + 3 * t**3) / 6 if t < 1 else (2 - t) ** 3 / 6

        a = {j: cubic(Q(1, 4) - j) for j in range(-1, 3)}
        assert a == seq([27, 235, 121, 1], -1)
    elif order == 4:
        a = seq([1, 10, 5], -1)
    else:
        raise ValueError(order)
    # Impulse of coarse sample zero. left and right output phases.
    lift = {1 - 2 * j: v for j, v in a.items()} | {2 * j: v for j, v in a.items()}
    linear = {i: 1 - abs(Q(2 * i - 7, 16)) for i in range(-4, 12)}
    return conv(dil(lift, 8), linear), a


def check():
    for mode in [0, 32, 54, 100, 132, 154, 200, 201]:
        f = analysis(mode)
        g, a = synthesis(mode)
        for data in [f, g]:
            assert min(data) + max(data) == 15
            assert all(data[15 - i] == v for i, v in data.items())
        assert sum(f.values()) == 1 and sum(i * v for i, v in f.items()) == Q(15, 2)
        for i in range(16):
            # Collapsed zero-insertion FIR versus the literal nested algorithm.
            model = {k: v for k in range(-8, 9) if (v := g.get(i - 16 * k))}
            assert sum(model.values()) == 1
            assert sum((16 * k + Q(15, 2)) * v for k, v in model.items()) == i
            lo = (i + 4) // 8 - 1
            t = Q(2 * i - 7 - 16 * lo, 16)
            staged = {}
            for j, v in [(lo, 1 - t), (lo + 1, t)]:
                for k, u in a.items():
                    pos = j // 2 + (k if j % 2 else -k)
                    staged[pos] = staged.get(pos, 0) + u * v
            assert {i: v for i, v in staged.items() if v} == model
        print(
            mode,
            "analysis",
            min(f),
            max(f),
            len(f),
            "synthesis",
            min(g),
            max(g),
            len(g),
            "all 16 phases exact",
        )


if __name__ == "__main__":
    check()
