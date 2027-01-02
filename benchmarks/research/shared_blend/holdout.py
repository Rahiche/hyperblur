"""Frozen transfer test on actual Flutter source renders. Save just the five
exact sufficient statistics, never the uncompressed source images."""

import csv
import hashlib
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

from bounds import DEN, FIT, HERE, bank
from challenge import levels, nearest, refined
from codec import decode4, fields, quant
from evaluate import masks
from model import BITS, C, blur, local, moments
from packing import SCALES

# Orbit, tide and drift are sharp exports of benchmarks/live/scenes.frag.
# Retain 66 complete rows, with 12 of those at each end as real context.
CROP = np.s_[12:-12, 12:-12]
DATA = HERE / "flutter.npz"


def import_png(path):
    def load(tag):
        p = path / (tag + ".png")
        print(tag, hashlib.sha256(p.read_bytes()).hexdigest(), file=sys.stderr)
        a = np.asarray(Image.open(p))[:2112]
        assert a.shape == (2112, 3840, 4) and (a[:, :, 3] == 255).all()
        return a[:, :, :3]

    a = load("orbit")
    pairs = {}
    for name in ["drift", "tide"]:
        b = load(name)
        delta = []
        for j in range(3):
            m, q = moments(a[:, :, j].astype(float), b[:, :, j].astype(float))
            z = np.array([m, *q])
            # All denominators divide 2*1024*64^2. Maximum possible
            # magnitude 127.5*2^23 fits in a signed 32-bit integer.
            v = (z * (2**23)).astype("<i4")
            assert np.array_equal(z, v / (2**23))
            delta.append(v)
        pairs[name] = np.array(delta)
    np.savez_compressed(DATA, **pairs)


def adversary(m, q, row):
    # Each mask vertex has one signing variable shared by four cells.
    # For each output, take abs AFTER summing its four contributions.
    g = np.array(row[:0:-1] + row) / DEN
    mat = np.zeros((24, 24, 4))
    for k, (dy, dx) in enumerate(BITS):
        mat[dy : dy + 23, dx : dx + 23, k] = np.outer(g, g)
    # For interior outputs these slices never wrap past the last vertex.
    # At the right/bottom endpoint the zero coefficients suppress wraps.
    cols = np.array([np.roll(z, p, (0, 1)) for p, z in zip(BITS, q)])
    padded = np.pad(cols, ((0, 0), (0, 1), (0, 1)), mode="wrap")
    h, w = m.shape
    v = np.zeros((h - 22, w - 22))
    for (i, j), a in np.ndenumerate(mat[:, :, 0]):
        weight = mat[i, j]
        if weight.any():
            v += abs(
                np.einsum(
                    "i,iyx->yx", weight, padded[:, i : i + h - 22, j : j + w - 22]
                )
            )
    v = v[1:-1, 1:-1]
    b = blur(m, row)[CROP]
    diff = abs(b) + v
    # Verify the maximizing binary mask by running it through the renderer.
    y, x = np.unravel_index(np.argmax(diff), diff.shape)
    y += 1
    x += 1
    sign = np.einsum("yxi,iyx->yx", mat, padded[:, y : y + 24, x : x + 24])
    r = np.ones_like(m)
    r[np.ix_(np.arange(y, y + 24) % h, np.arange(x, x + 24) % w)] = np.where(
        sign < 0, -1, 1
    ) * (-1 if b[y - 1, x - 1] < 0 else 1)
    actual = abs(blur(local(m, q, r) - C, row)[y + 11, x + 11])
    assert abs(actual - diff.max()) < 1e-9
    y, x = np.unravel_index(np.argmax(v), v.shape)
    y += 1
    x += 1
    sign = np.einsum("yxi,iyx->yx", mat, padded[:, y : y + 24, x : x + 24])
    r[y : y + 24, x : x + 24] = np.where(sign < 0, -1, 1)
    jump = blur(local(m, q, r) - local(m, q, -r), row)[y + 11, x + 11]
    assert abs(jump - 2 * v.max()) < 1e-9
    return diff.max(), 2 * v.max()


def run():
    rules = json.loads((HERE / "rules.json").read_text())
    improved = json.loads((HERE / "refined.json").read_text())
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "pair",
            "channel",
            "method",
            "sigma",
            "wipe_rms",
            "wipe_peak",
            "delta_rms",
            "delta_peak",
            "worst_mask",
            "worst_jump",
        ]
    )
    for pair, arr in np.load(DATA).items():
        for channel, z in zip("RGB", arr / (2**23)):
            m, q = z[0], z[1:]
            # Use true 4K viewport dimensions for the wave, cropping to our
            # complete cells. The scene loop wraps at the grid outside CROP.
            rs = next(masks((68, 120)))[1][:, :66]
            # One ideal round per full-range UNORM8 field, no intermediate
            # target loss. Also include uniform zero-preserving 8-bit fields.
            mid = np.rint(m + C) - C
            raw = (np.rint(4 * q + C) - C) / 4
            cs = [("corner40", (mid, raw))]
            for name in ("corner", "walsh", "vertex"):
                books = [levels(8, 0, float(h)) for h in SCALES[name]]
                u, *d = [b[nearest(a, b)] for a, b in zip([m, *fields(name, q)], books)]
                cs.append((name + "40zero", (u, decode4(name, np.array(d)))))
                a, b = refined(name, ([8] * 5, [0] * 5), m, q)
                cs.append((name + "40joint", (a, b)))
            for name in ("corner", "walsh", "vertex"):
                cs.append((name, quant(name, rules[name], m, q)))
                # True nearest decoded value on the *same* nonlinear grid.
                books = [
                    levels(n, k, float(h))
                    for n, k, h in zip(*improved[name], SCALES[name])
                ]
                u, *d = [b[nearest(a, b)] for a, b in zip([m, *fields(name, q)], books)]
                v = decode4(name, np.array(d))
                a, b = refined(name, improved[name], m, q)
                cs.append((name + "Fixed", (u, v)))
                cs.append((name + "Static", (a, v)))
                cs.append((name + "Joint", (a, b)))
            for method, (u, v) in cs:
                a, d = u - m, v - q
                frames = np.stack([local(a, d, r) - C for r in rs])
                for s, row in zip(FIT[5][0], bank(5)):
                    filtered = blur(frames, row)[:, 12:-12, 12:-12]
                    step = np.diff(filtered, axis=0)
                    out.writerow(
                        [
                            pair,
                            channel,
                            method,
                            s,
                            np.mean(filtered**2) ** 0.5,
                            abs(filtered).max(),
                            np.mean(step**2) ** 0.5,
                            abs(step).max(),
                            *adversary(a, d, row),
                        ]
                    )


if __name__ == "__main__":
    if len(sys.argv) > 1:
        import_png(Path(sys.argv[1]))
    else:
        run()
