"""Exact integer/rational upper bounds for ONE final strip query, not earlier gates."""

import csv
import gzip
import sys
from collections import defaultdict
from fractions import Fraction as Q
from functools import cache
from pathlib import Path

UNIT = 1 << 144


def upper(n, d):
    return (n + d - 1) // d


@cache
def weight(i, s):
    # 0 <= i^2/(32*s^2) <= 25/32. Consecutive alternating Taylor
    # sums bound exp(-i^2/(32*s^2)). Four outward squarings give exp(-i^2/(2*s^2)).
    b = Q(-i * i, 32 * s * s)
    assert -1 < b <= 0
    t = y = Q(1)
    for j in range(1, 29):
        t = t * b / j
        y += t
    z = y + t * b / 29
    lo = z.numerator * UNIT // z.denominator
    hi = upper(y.numerator * UNIT, y.denominator)
    for _ in range(4):
        lo, hi = lo * lo // UNIT, upper(hi * hi, UNIT)
    return lo, hi


def intervals(s):
    a = {i: weight(abs(i), s) for i in range(-5 * s, 5 * s + 1)}
    l, h = map(sum, zip(*a.values()))
    return {i: (lo * UNIT // h, upper(hi * UNIT, l)) for i, (lo, hi) in a.items()}


def ga(n, p):
    return Q(n, 2**p - n)


def bounds(path):
    coef = defaultdict(dict)
    with gzip.open(path, "rt") as f:
        for r in csv.DictReader(f):
            d = coef[int(r["sigma"]), int(r["phase"]), r["kind"]]
            off = int(r["offset"])
            assert off not in d
            n, k = float.fromhex(r["hex"]).as_integer_ratio()
            assert UNIT % k == 0
            d[off] = n * (UNIT // k)
    stencil = [1]
    for _ in range(6):
        stencil = [sum(stencil[max(0, i - 3) : i + 1]) for i in range(len(stencil) + 3)]
    assert sum(stencil) == 4096 and len(stencil) == 19
    for s in range(32, 97, 16):
        target = intervals(s)
        code = coef[s, -1, "target"]
        assert set(code) == set(target)

        def worst(d, target=target):
            return Q(
                sum(
                    max(abs(d.get(i, 0) - v) for v in target.get(i, (0, 0)))
                    for i in target.keys() | d.keys()
                ),
                UNIT,
            )

        tg = worst(code)
        vals = []
        for p in range(4):
            m = coef[s, p, "mask"]
            b = coef[s, p, "strip"]
            assert len(m) == 5 * s // 2 + 1 and len(b) == 38
            a = defaultdict(int)
            for i, v in m.items():
                assert v % 4096 == 0
                for j, k in enumerate(stencil):
                    a[i + j - 9] += k * (v // 4096)
            e = worst(a)
            for i, v in b.items():
                a[i] += v
            vals.append(
                (
                    e,
                    worst(a),
                    Q(sum(map(abs, b.values())), UNIT),
                    Q(sum(map(abs, m.values())), UNIT),
                )
            )
        e, r, h, m = map(max, zip(*vals))
        approx = 128 * (2 * r + e * e)
        # Path-wise roundoff envelopes with explicit slack. See derivation.
        mixed = 2 * 128 * h * ((1 + tg) * (1 + ga(96, 24)) - 1)
        fp64 = (128 * (m * m + 2 * h * (1 + tg) * (1 + ga(96, 24))) + 128) * ga(
            4096, 53
        )
        total = approx + mixed + fp64 + Q(1, 10**23)
        tol = Q.from_float({32: 6.0e-7, 48: 6.0e-8}.get(s, 1.0e-8))
        assert total < tol
        yield [
            s,
            *[float(x) for x in [e, r, h, m, tg, approx, mixed, fp64, total, tol]],
        ]


if __name__ == "__main__":
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        [
            "sigma",
            "unfixed_L1",
            "after_strip_L1",
            "strip_norm",
            "mask_norm",
            "target_L1",
            "model",
            "fp32_and_target",
            "fp64",
            "total",
            "source_trigger",
        ]
    )
    w.writerows(bounds(Path(sys.argv[1])))
