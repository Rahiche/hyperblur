"""Integer/rational uniform bound for the mixed four-field encoder."""

import csv
import sys
from fractions import Fraction as F
from itertools import product
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bounds import BITS, DEN, C, gain, joint, spectra


def pairs(row):
    # Vertices -11..12. A positive pair at j spends equal mass at j,j+1.
    g = row[:0:-1] + row
    d = [x - y for x, y in zip(g + [0], [0] + g)]
    rem = list(map(abs, d))
    a = []
    for j in range(len(d) - 1):
        m = min(rem[j : j + 2])
        a.append(m)
        rem[j] -= m
        rem[j + 1] -= m
    # Average the allocation with its reflection. Return doubled masses.
    a = [x + y for x, y in zip(a, a[::-1])]
    assert all(x + y <= 2 * abs(z) for x, y, z in zip(a + [0], [0] + a, d))
    assert sum(abs(z) for z in d) == 2 * row[0]
    return d, a


def dc_lower(row):
    # Repeat the same quadrant pattern throughout the grid, including M.
    slopes = [
        (F(x + y, DEN), F(x - y, 2 * DEN)) for x, y in zip(row, row[1:] + [0]) if x + y
    ]
    breaks = {F(0), F(1)} | {b / (a + b) for a, b in slopes}
    mu = min(sum(max(u * a, (1 - u) * b) for a, b in slopes) for u in breaks)
    return C * mu**2


def identity(a, b, den, l, u):
    # Coefficient check on the 16 possible impulse positions of H.
    h = [a, -b, b, -a]
    rhs = {
        (y, x): l * h[1 + y] * h[1 + x] / den
        for y, x in product(range(-1, 3), repeat=2)
    }
    for p, (y, x) in enumerate(BITS):
        rhs[y, x] += (l - 1) * F((-1) ** (x + y), 4)
        for j, (dy, dx) in enumerate(BITS):
            rhs[2 * y - 1 + dy, 2 * x - 1 + dx] += u[3 ^ p ^ j] * F(
                (-1) ** (dx + dy), 4
            )
    assert not any(rhs.values())


def group_bound(a=4, b=9, den=256, l=F(1, 4)):
    # K has 1D factors [a,-b,b,-a] and 2D denominator den.
    # Neighbor coefficients from outside toward the common central vertex.
    u = (1 - l) - 4 * l * b * b / den
    v = -4 * l * a * b / den
    w = -4 * l * a * a / den
    identity(a, b, den, l, [u, v, v, w])
    phis = [
        ((64 - y) * (64 - x), (64 - y) * x, y * (64 - x), y * x)
        for y, x in product(range(1, 64, 2), repeat=2)
    ]
    avg = lambda z: sum(z, F(0)) / (1024 * 4096)
    diagonal = 4 * avg(abs(w * i + v * (j + k) + u * m) for i, j, k, m in phis)
    norms = {}
    for beta in product([-1, 1], repeat=4):
        mean = F(sum(beta), 4)
        center = avg(
            max(
                abs(sum(s * p for s, p in zip(beta, phi)) - (1 - l) * mean * 4096),
                abs(mean * l) * 4096,
            )
            for phi in phis
        )
        norms[beta] = center + abs(mean) * diagonal
    return max(norms.values()), norms


def leakage(row, a=4, b=9, den=256):
    g = [0] * 3 + row[:0:-1] + row + [0] * 3
    v = [a * (g[i] - g[i + 3]) - b * (g[i + 1] - g[i + 2]) for i in range(len(g) - 3)]
    # First pass used |H_v|<=C separately. Keep that reference.
    coarse = F(sum(map(abs, v)) ** 2, den * DEN**2)
    # A cell contributes to adjacent H with opposite signs. Tensor product.
    x = sum(
        abs((64 - i) * w - i * z)
        for w, z in zip([0] + v, v + [0])
        for i in range(1, 64, 2)
    )
    exact = F(x * x, den * (32 * 64 * DEN) ** 2)
    assert 0 <= exact <= coarse
    return exact, coarse


def bound(row, norm, a=4, b=9, den=256):
    _d, p = pairs(row)
    total = F(row[0] ** 2, DEN**2)
    covered = F(sum(p) ** 2, 4 * DEN**2)
    assert 0 <= covered <= total
    leak, _ = leakage(row, a, b, den)
    return C * (total - (1 - norm) * covered + leak), covered / total, C * leak


def main():
    norm, each = group_bound()
    print("Uniform block coefficient", norm, float(norm), file=sys.stderr)
    print("Distinct pattern norms", sorted(set(each.values())), file=sys.stderr)
    ctrl = group_bound(1, 3, 32, F(5, 16))[0]
    print("Third difference coefficient", ctrl, float(ctrl), file=sys.stderr)
    with (Path(__file__).resolve().parents[1] / "results/bounds.csv").open() as file:
        prior = list(csv.DictReader(file))
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "family",
            "sigma",
            "split_lower",
            "quarter",
            "mixed_bound",
            "coverage",
            "leakage",
            "third_diff_bound",
            "exact_fraction",
            "third_fraction",
            "coarse_main",
            "coarse_third",
            "free_lower",
            "quincunx",
        ]
    )
    for (family, s, row), base in zip(spectra(), prior, strict=True):
        assert float(base["sigma"]) == s and family == base["family"]
        val, fraction, leak = bound(row, norm)
        old = C * gain(row) ** 2
        v2, _, leak2 = bound(row, ctrl, 1, 3, 32)
        previous = val - leak + C * leakage(row)[1]
        previous2 = v2 - leak2 + C * leakage(row, 1, 3, 32)[1]
        quarter = max(joint(row, "quarter", p) for p in BITS)
        assert abs(float(quarter) - float(base["quarter"])) < 1e-9
        assert max(val, v2) < min(old, quarter)
        if family == "fit5p4":
            assert previous < min(old, quarter) and fraction == 1
        out.writerow(
            [
                family,
                s,
                float(old),
                float(quarter),
                float(val),
                float(fraction),
                float(leak),
                float(v2),
                str(val),
                str(v2),
                float(previous),
                float(previous2),
                float(dc_lower(row)),
                base["quincunx"],
            ]
        )


if __name__ == "__main__":
    main()
