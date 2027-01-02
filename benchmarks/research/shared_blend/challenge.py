"""Strong nonlocal rounding controls. Refit bit splits with joint rounding.
Same decoder class and bit count. Extra encoder computation is not timed."""

import csv
import json
import sys
from functools import lru_cache
from itertools import product

import numpy as np

from bounds import BITS, HERE, bank
from codec import compand, decode4, energy, fields, generate, weights
from evaluate import masks, metrics, scenes
from model import C, W, blur, forward, hadamard, inverse, local, moments
from packing import SCALES


@lru_cache(None)
def levels(n, k, s):
    h = 2 ** (n - 1) - 1
    return C * s * compand(np.arange(-h, h + 1) / h, k, True)


def nearest(x, book):
    p = np.clip(np.searchsorted(book, x), 1, len(book) - 1)
    return p - (2 * x < book[p] + book[p - 1])


@lru_cache(None)
def normal(shape):
    u = np.zeros(shape)
    u[0, 0] = 1
    return np.mean([blur(blur(u, row), row) for row in bank(5)], axis=0)


def improve_static(m, book):
    # Single-coordinate exact minimization. The operator is circulant.
    kernel = normal(m.shape)
    y = book[nearest(m, book)]
    grad = np.fft.ifft2(np.fft.fft2(kernel) * np.fft.fft2(y - m)).real
    mid = (book[:-1] + book[1:]) * 0.5
    order = np.random.default_rng(3913).permutation(y.size)
    for _ in range(4):
        count = 0
        for i in order:
            j, k = divmod(int(i), y.shape[1])
            value = book[np.searchsorted(mid, y[j, k] - grad[j, k] / kernel[0, 0])]
            if y[j, k] != value:
                grad += (value - y[j, k]) * np.roll(kernel, (j, k), (0, 1))
                y[j, k] = value
                count += 1
        if count == 0:
            break
    return y


def improve(name, q, books):
    # Contrast loss in vertex coordinates. For vertex coding each scalar
    # nearest-neighbor solution is already a global optimum on this lattice.
    z = fields(name, q)
    y = np.stack([b[nearest(v, b)] for v, b in zip(z, books)])
    if name == "vertex":
        return inverse(y)
    wt = weights()
    if name == "corner":
        # Jointly optimize the four incident corner codes for each vertex.
        # Search all +/- one-code changes in a block, then recenter.
        assert all(np.array_equal(b, books[0]) for b in books)
        b = books[0]
        p = np.array([np.roll(v, k, (0, 1)) for k, v in zip(BITS, q)])
        idx = nearest(p, b)
        d = np.array(list(product((-1, 0, 1), repeat=4)))[:, :, None, None]
        for _ in range(3):
            cand = np.clip(idx[None] + d, 0, len(b) - 1)
            e = np.einsum("ij,ajxy->aixy", W, b[cand] - p)
            score = np.einsum("i,aixy->axy", wt, e**2)
            winner = np.argmin(score, 0)
            best = np.take_along_axis(cand, winner[None, None], axis=0)[0]
            if np.array_equal(best, idx):
                break
            idx = best
        return np.stack(
            [np.roll(v, (-i, -j), (0, 1)) for (i, j), v in zip(BITS, b[idx])]
        )
    # Walsh cell coordinates have a diagonal 4x4 normal submatrix because
    # each corner uses a different independent mask sign. Four parity
    # classes ensure no two cells updated at once touch the same vertex.
    for _ in range(6):
        for i, j in BITS:
            v = forward(hadamard(y - z) / 4)
            g = hadamard(inverse(v * wt[:, None, None])) * 4 / wt.sum()
            for k, b in enumerate(books):
                r = y[k, i::2, j::2]
                r[:] = b[nearest(r - g[k, i::2, j::2], b)]
    return hadamard(y) / 4


def fit():
    # Repeat the uniform-allocation search with companding parameters fixed
    # to the previous fit. Move up to 3 bits per coordinate.
    seeds = [moments(*generate(i)) for i in (11, 12, 13)]
    rules = json.loads((HERE / "rules.json").read_text())
    static = {}
    output = {}
    for name, (bits, curves) in rules.items():
        sc = list(map(float, SCALES[name]))

        def books(nums, curves=curves, sc=sc):
            return [levels(n, k, s) for n, k, s in zip(nums, curves, sc)]

        choices = []
        for m, a, b in product(range(5, 11), range(3, 11), range(3, 10)):
            d = 32 - m - a - 2 * b
            nums = [m, a, b, b, d]
            if not 3 <= d <= 10 or max(abs(i - j) for i, j in zip(bits, nums)) > 3:
                continue
            if name == "corner" and not a == b == d:
                continue
            l = books(nums)
            sk = (m, curves[0])
            if sk not in static:
                static[sk] = np.mean(
                    [energy(improve_static(x, l[0]) - x, q * 0) for x, q in seeds]
                )
            e = np.mean([energy(x * 0, improve(name, q, l[1:]) - q) for x, q in seeds])
            choices.append((e + static[sk], nums))
        loss, nums = min(choices)
        print(name, len(choices), loss**0.5, nums, file=sys.stderr)
        output[name] = nums, curves
    return output


def refined(name, rule, m, q):
    bits, curves = rule
    books = [levels(n, k, float(s)) for n, k, s in zip(bits, curves, SCALES[name])]
    u, v = improve_static(m, books[0]), improve(name, q, books[1:])
    # Verify realizability by an actual fixed-width codeword per site.
    word = np.zeros_like(m, dtype=np.uint32 if sum(bits) == 32 else np.uint64)
    for x, b, n in zip([u, *fields(name, v)], books, bits):
        i = nearest(x, b)
        assert abs(b[i] - x).max() < 1e-10
        word = (word << n) | i.astype(word.dtype)
    z = []
    for b, n in zip(books[::-1], bits[::-1]):
        z.append(b[word & ((1 << n) - 1)])
        word >>= n
    assert sum(bits) in (32, 40) and not word.any()
    return z[-1], decode4(name, np.array(z[-2::-1]))


def test(rules, w):
    from itertools import chain

    from codec import quant

    for label, a, b in chain(((i, *generate(i)) for i in range(100, 112)), scenes()):
        m, q = moments(a, b)
        for name, rule in rules.items():
            u, v = refined(name, rule, m, q)
            avg = energy(u - m, v - q)
            x, y = quant(name, rule, m, q)
            assert avg <= energy(x - m, y - q) + 1e-10
            for style, rs in masks(m.shape):
                z = np.stack([local(u, v, r) - local(m, q, r) for r in rs])
                vals = np.array([metrics(z, row) for row in bank(5)])
                rms, peak, drms, dpeak = vals.T
                w.writerow(
                    [
                        label,
                        name,
                        style,
                        avg**0.5,
                        np.mean(rms**2) ** 0.5,
                        max(peak),
                        np.mean(drms**2) ** 0.5,
                        max(dpeak),
                    ]
                )


if __name__ == "__main__":
    if "--fit" in sys.argv:
        print(json.dumps(fit(), indent=2))
    else:
        w = csv.writer(sys.stdout, lineterminator="\n")
        w.writerow(
            [
                "seed",
                "method",
                "mask",
                "iid_exact_rms",
                "rms",
                "peak",
                "delta_rms",
                "delta_peak",
            ]
        )
        test(json.loads((HERE / "refined.json").read_text()), w)
