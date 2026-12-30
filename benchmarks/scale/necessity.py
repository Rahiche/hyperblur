"""Lower bounds for arbitrary placement of unmodified maximum-entropy levels.

A witness is a binary 23x23 input and a line in the variance/response plane.
Outside its gap the response lies above the line. Inside, at a specific
point, it lies more than the tolerance below. Thus each disjoint open gap
requires an interior knot for exact variance interpolation.
"""

from itertools import pairwise

from certificate import MAX_V_ERROR, NORM, E, Q, distance, reference

# Gaps identified numerically. Integer widths in 0.0001 pixel units.
GAPS = {
    1: [480000, 532496, 596455, 667471, 744394, 830066, 927188, 1037230],
    2: [480000, 558217, 653822, 761802, 888075, 1039165],
    4: [480000, 603607, 757044, 949128],
}
LOW, HIGH = 2 * Q, 165 * Q // 16


def at_variance(v):
    # Pick a nearby rational parameter to design a witness.
    lo, hi = 1 << 24, 1 << 25
    while hi - lo > 1:
        p = (hi + lo) // 2
        if reference(p, 25)[0] < v:
            lo = p
        else:
            hi = p
    return reference(lo, 25)


def verify(a, b, tol):
    _, ka = at_variance(a)
    _, kb = at_variance(b)

    # Choose an interior test point with a separating binary response.
    def witness(j):
        v, k = at_variance(a + (b - a) * j // 100)
        mask = [
            i
            for i, (x, y, z) in enumerate(zip(ka, kb, k))
            if (b - v) * x + (v - a) * y > (b - a) * z
        ]

        def response(arr):
            return 510 * sum(arr[i] for i in mask)

        fa, fb = response(ka), response(kb)

        def secant(x):
            return (b - x) * fa + (x - a) * fb

        # Scale all line evaluations by b-a. Subtract a strict safety margin.
        def line(x):
            return secant(x) - (b - a) * (NORM // 300)

        assert a < v and v + MAX_V_ERROR < b
        margin = min(line(v), line(v + MAX_V_ERROR)) - (b - a) * (
            response(k) + 2 * E + tol * NORM
        )
        return margin, line, response

    gap, line, response = max((witness(j) for j in range(39, 59)), key=lambda t: t[0])
    assert gap > 0, (a, b, tol, gap / (b - a) / NORM)

    def check(p, depth, left, right):
        start = max(LOW, left[0])
        end = min(HIGH, right[0] + MAX_V_ERROR)
        if end < start or (start > a and end < b):
            return 0
        # The exact response at the left end dominates its rounded-down
        # product. Event probability variation is bounded by total variation.
        bottom = response(left[1]) - distance(left[1], right[1]) - 2 * E
        if bottom * (b - a) >= max(line(start), line(end)):
            return 1
        assert depth < 32, (tol, a, b, p, depth)
        mid = reference(2 * p + 1, depth + 1)
        return check(2 * p, depth + 1, left, mid) + check(
            2 * p + 1, depth + 1, mid, right
        )

    low, high = reference(1, 1), reference(1, 0)
    assert low[0] + MAX_V_ERROR < LOW and high[0] > HIGH
    return check(1, 1, low, high), gap / (b - a) / NORM


if __name__ == "__main__":
    for limit, widths in GAPS.items():
        edges = [s * s * Q // (1024 * 10**8) - Q // 4 for s in widths]
        assert (
            LOW == edges[0]
            and edges[-1] <= HIGH
            and all(x < y for x, y in pairwise(edges))
        )
        stats = [verify(a, b, limit) for a, b in pairwise(edges)]
        print(
            f"{limit} code tolerance requires at least {len(edges) + 1} unmodified levels, "
            f"{len(stats)} forced interior knots, {sum(n for n, _ in stats)} intervals, "
            f"minimum strict margin {min(m for _, m in stats):.6f}"
        )
