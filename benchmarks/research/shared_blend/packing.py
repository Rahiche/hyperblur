"""Fixed-rate alternatives. Independent signed uniform quantizers."""

from fractions import Fraction as F
from functools import lru_cache
from itertools import product

from bounds import DEN, C, bank

SCALES = {
    "walsh": (1, 1, F(1, 2), F(1, 2), F(1, 4)),
    "corner": (1, F(1, 4), F(1, 4), F(1, 4), F(1, 4)),
    "vertex": (1, 1, 1, 1, 1),
}


@lru_cache(None)
def choose(name, budget):
    t = F(bank(5)[0][0], DEN)

    def bound(bits):
        m, a, b, c, d = [F(s, 2**n - 2) for s, n in zip(SCALES[name], bits)]
        if name == "vertex":
            return C * (m + a + (b + c) * t + d * t * t)
        if name == "corner":
            return C * (m + a + b + c + d)
        # For +/-1 mask corners the normalized Hadamard is a signed unit
        # vector or has four entries of absolute magnitude 1/2.
        return C * (m + max(a, b, c, d, (a + b + c + d) / 2))

    options = (
        (m, a, x, x, budget - m - a - 2 * x)
        for m, a, x in product(range(2, 15), repeat=3)
        if 2 <= budget - m - a - 2 * x <= 14
    )
    bits = min(options, key=bound)
    return bits, bound(bits)


if __name__ == "__main__":
    for budget in [24, 32, 40]:
        for name in SCALES:
            b, e = choose(name, budget)
            print(budget, name, *b, float(e))
