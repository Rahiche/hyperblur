"""One more matched test. Optimize 32-bit allocation and scalar companding
using the *exact* average loss over iid fair binary mask vertices."""

import csv
import json
import sys
from itertools import product

import numpy as np
from scipy.ndimage import gaussian_filter

from bounds import DEN, HERE, bank
from evaluate import masks, metrics, pack
from model import C, W, blur, forward, hadamard, inverse, local, moments
from packing import SCALES


def weights():
    rows = []
    for row in bank(5):
        g = np.r_[0, row[:0:-1], row, 0] / DEN
        lo, hi = [np.sum(a * a) / 4 for a in (g[1:] + g[:-1], g[1:] - g[:-1])]
        rows.append([lo**2, lo * hi, lo * hi, hi**2])
    return np.mean(rows, axis=0)


def fields(name, q):
    if name == "vertex":
        return forward(q)
    return hadamard(q) if name == "walsh" else q


def decode4(name, z):
    if name == "vertex":
        return inverse(z)
    return hadamard(z) / 4 if name == "walsh" else z


def compand(x, k, undo=False):
    if not k:
        return x
    return np.sinh(x * np.arcsinh(k)) / k if undo else np.arcsinh(x * k) / np.arcsinh(k)


def scalar(x, n, k):
    h = 2 ** (n - 1) - 1
    return compand(np.rint(h * compand(x, k)) / h, k, True)


def quant(name, rule, m, q):
    bits, curves = rule
    s = np.array(SCALES[name], float)
    z = np.array([m, *fields(name, q)]) / (s[:, None, None] * C)
    y = pack(np.array([C * compand(a, k) for a, k in zip(z, curves)]), np.ones(5), bits)
    y = np.array([C * h * compand(a / C, k, True) for a, h, k in zip(y, s, curves)])
    return y[0], decode4(name, y[1:])


def energy(m, q):
    # Mask expectation for independently generated +/-1 at vertices. The
    # static part and each vertex are orthogonal in expectation.
    base = np.mean([np.mean(blur(m, row) ** 2) for row in bank(5)])
    return base + weights() @ np.mean(forward(q) ** 2, axis=(1, 2))


def generate(seed):
    """Independent synthetic images for calibration and replication."""
    rng = np.random.default_rng(seed)
    size = (768, 1024)

    def layer():
        z = rng.normal(110, 35)
        for width, amp in ((2, 24), (11, 33), (54, 42)):
            v = gaussian_filter(rng.standard_normal(size), width, mode="wrap")
            z = z + v * (amp / v.std())
        for _ in range(40):
            y, x = rng.integers(size)
            h, w = rng.integers(3, 255, 2)
            z[y : y + h, x : x + w] = rng.uniform(0, 255)
        return np.clip(np.rint(z), 0, 255)

    return layer(), layer()


def train():
    trainset = [moments(*generate(i)) for i in (11, 12, 13)]
    rules = {}
    for name in ["vertex", "walsh", "corner"]:
        scales = np.array(SCALES[name], float) * C
        data = (
            np.array([[m, *fields(name, q)] for m, q in trainset])
            / scales[None, :, None, None]
        )
        # One common rule for the x and y detail. For the cell bases,
        # contrast loss is not diagonal. Score all four residuals jointly.
        variants = [(b, c) for b in range(3, 11) for c in [0, 4, 16, 64]]
        e = np.stack(
            [
                (data - scalar(data, b, c)) * scales[None, :, None, None]
                for b, c in variants
            ],
            0,
        )
        static = np.mean(
            [np.mean(blur(e[:, :, 0], row) ** 2, axis=(1, 2, 3)) for row in bank(5)], 0
        )
        # Cache a small Gram matrix between residual choices for each pair
        # of source coordinates. Each term is linear before squaring.
        batches = []
        for j in range(4):
            if name == "vertex":
                u = np.zeros((len(variants), len(trainset), 4, *data.shape[-2:]))
                u[:, :, j] = e[:, :, j + 1]
            else:
                d = np.eye(4)[j] if name == "corner" else W[j] / 4
                u = np.stack(
                    [
                        np.roll(e[:, :, j + 1] * v, divmod(i, 2), (-2, -1))
                        for i, v in enumerate(d)
                    ],
                    2,
                )
                u = np.einsum("ij,abjxy->abixy", W, u)
            batches.append(
                (u * np.sqrt(weights())[None, None, :, None, None]).reshape(
                    len(variants), -1
                )
            )
        mat = np.vstack(batches)
        gram = mat @ mat.T / (data.shape[0] * np.prod(data.shape[-2:]))
        best = {}
        for i, j, k in product(range(len(variants)), repeat=3):
            idx = [i, j, j, k]
            if name == "corner" and not (i == j == k):
                continue
            left = 32 - sum(variants[a][0] for a in idx)
            if left < 3 or left > 10:
                continue
            if left not in best:
                best[left] = min(
                    (static[h], h) for h, (b, c) in enumerate(variants) if b == left
                )
            qidx = np.arange(4) * len(variants) + idx
            loss = best[left][0] + gram[np.ix_(qidx, qidx)].sum()
            winner = (loss, [best[left][1]] + idx)
            if winner < best.get(-1, (np.inf, [])):
                best[-1] = winner
        loss, ids = best[-1]
        rules[name] = bits, curves = tuple(map(list, zip(*(variants[h] for h in ids))))
        measured = []
        for m, q in trainset:
            u, v = quant(name, rules[name], m, q)
            measured.append(energy(u - m, v - q))
        assert abs(np.mean(measured) - loss) < 1e-10
        print(name, bits, curves, "calibration RMS", loss**0.5, file=sys.stderr)
    return rules


def test(rules, w):
    for seed in range(100, 112):
        m, q = moments(*generate(seed))
        for name, rule in rules.items():
            u, v = quant(name, rule, m, q)
            avg = energy(u - m, v - q)
            for style, rs in masks(m.shape):
                z = np.stack([local(u, v, r) - local(m, q, r) for r in rs])
                vals = np.array([metrics(z, row) for row in bank(5)])
                rms, peak, drms, dpeak = vals.T
                w.writerow(
                    [
                        seed,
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
        print(json.dumps(train(), indent=2))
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
        test(json.loads((HERE / "rules.json").read_text()), w)
