"""Exact constants for §7.24. The continuous collision uses Borsuk–Ulam.

All pixel centers and two-dimensional basis weights are dyadic. Include
every partial width, both exterior guards and an oscillating stripe pair.
"""

from fractions import Fraction as F
from itertools import product
from random import Random

N = 32
FULL = F(255)
PAIRS = list(product(range(2), repeat=2))


def weights(n, tile):
    assert 1 <= n <= N and -2 <= tile <= 2
    right = [F(2 * min(n - 1, max(0, tile * N + i)) + 1, 2 * N) for i in range(N)]
    return [tuple((1 - x, x)) for x in right]


def check():
    half = N // 2
    w = weights(N, 0)
    t = [
        [sum(w[i][k] for i in range(half * j, half * (j + 1))) / half for k in range(2)]
        for j in range(2)
    ]
    assert t == [[F(3, 4), F(1, 4)], [F(1, 4), F(3, 4)]]
    inv = [[F(3, 2), -F(1, 2)], [-F(1, 2), F(3, 2)]]

    def square(a):
        return [[a[i][x] * a[j][y] for x, y in PAIRS] for i, j in PAIRS]

    T, U = square(t), square(inv)
    for i, j in product(range(4), repeat=2):
        assert sum(T[i][k] * U[k][j] for k in range(4)) == (i == j)
    assert max(sum(map(abs, row)) for row in U) == 4
    # E_s |t + sum_i s_i z_i| >= max(|t|, max_i |z_i|).
    # Invert the quadrant transfer to lower bound max_i |z_i|.
    c = 4 * max(sum(map(abs, row)) for row in U)
    assert FULL / 2 / (1 + c) == F(15, 2)

    assert FULL / 2 / (1 + c) / 3 == F(5, 2)  # Shared RGB summary

    # For each axis the factor used for encoding keeps signed data in range.
    for n, tile in product(range(1, 33), range(-2, 3)):
        axis = weights(n, tile)
        scale = 2 if tile == 0 and n == 32 else 1
        assert all(0 <= scale * sum(v) / N <= 1 for v in zip(*axis))

    # The two layers have identical 8- and 32-pixel means. A single shared
    # mask reverses its slope on adjacent mirrored tiles.
    for mirror in [True, False]:
        a = [FULL * int((x % 8 < 4) != mirror) for x in range(N)]
        assert all(sum(a[i : i + 8]) / 8 == FULL / 2 for i in range(0, N, 8))
        actual = (
            sum(
                w[i][int(mirror)] * v + w[i][int(not mirror)] * (FULL - v)
                for i, v in enumerate(a)
            )
            / N
        )
        assert actual - FULL / 2 == FULL / 16

    rng = Random(135)
    for n, m, tx, ty in [
        (32, 32, 0, 0),
        (17, 4, 0, 0),
        (1, 1, -2, 2),
        (31, 15, 1, 0),
        (9, 32, 0, -1),
    ]:
        xs, ys = weights(n, tx), weights(m, ty)
        layers = [(rng.randrange(256), rng.randrange(256)) for _ in range(n * m)]

        def sample(x, y):
            return layers[
                min(m - 1, max(0, ty * N + y)) * n + min(n - 1, max(0, tx * N + x))
            ]

        M = F(0)
        D = [F(0)] * 4
        pixels = []
        for x, y in product(range(N), repeat=2):
            a, b = sample(x, y)
            phi = [xs[x][i] * ys[y][j] for i, j in PAIRS]
            M += F(a + b, 2)
            for i in range(4):
                D[i] += (b - a) * phi[i]
            pixels.append((a, b, phi))
        mask = [F(rng.randrange(256), 255) for _ in range(4)]
        projected = M + sum((r - F(1, 2)) * d for r, d in zip(mask, D))
        direct = sum(
            a + (b - a) * sum(p * r for p, r in zip(phi, mask)) for a, b, phi in pixels
        )
        assert direct == projected
    print(
        "Checked exact projection, guards and constants. Four continuous coordinates incur at least 7.5 codes in the worst case."
    )


if __name__ == "__main__":
    check()
