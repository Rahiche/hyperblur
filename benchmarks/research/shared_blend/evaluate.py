"""Error against the exact projected blend plus a common wide filter.
No device textures, display quantization or frame history."""

import csv
import sys

import numpy as np
from PIL import Image

from bounds import HERE, S, spectra, taps
from model import (
    C,
    blur,
    corners,
    decode,
    direct,
    encode,
    forward,
    hadamard,
    inverse,
    local,
    mixed,
    moments,
)
from packing import SCALES, choose
from witness import worst


def pack(z, scales, bits, raw=False):
    # Actual bitstream, one uint32 per grid site. One reserved code per field.
    u = np.zeros(z.shape[1:], np.uint32)
    assert sum(bits) == 32
    for v, s, n in zip(z, scales, bits):
        k = (1 << (n - 1)) - 1
        assert (np.abs(v) <= s * C + 1e-9).all()
        q = np.rint(v * (k / C) / s).astype(np.int32) + k
        assert np.all((q >= 0) & (q <= k * 2))
        u = (u << n) | q.astype(np.uint32)
    if raw:
        return u
    out = []
    for s, n in zip(scales[::-1], bits[::-1]):
        k = (1 << (n - 1)) - 1
        out.append(((u & ((1 << n) - 1)).astype(float) - k) * (C / k) * s)
        u >>= n
    assert not u.any()
    return np.array(out[::-1])


def packed(base, q, name):
    v = {
        "corner": lambda: q,
        "walsh": lambda: hadamard(q),
        "vertex": lambda: forward(q),
    }[name]()
    bits, _ = choose(name, 32)
    m, *d = pack(np.array([base, *v]), np.array(SCALES[name], float), bits)
    q = {
        "corner": lambda: np.array(d),
        "walsh": lambda: hadamard(d) / 4,
        "vertex": lambda: inverse(d),
    }[name]()
    return m, q


def packed4(z, mode):
    # Sharp static range at each parity, via the l1 sum of contributions.
    slot = mixed(mode, z[0].shape)
    f = taps(mode)
    scale = np.ones_like(z[0])
    for p, w in f.items():
        if p != (0, 0):
            scale += np.roll(slot, p, (0, 1)) * abs(w / f[0, 0])
    return pack(z, [1, 1, 1, scale], [8] * 4)


def choices(base, q):
    yield "exact5", (base, q)
    yield "center2", (base, np.broadcast_to(q.sum(0) * 0.25, q.shape))
    w = hadamard(q)
    w[-1] = 0
    yield "cell4", (base, hadamard(w) / 4)
    v = forward(q)
    v[1:] = 0
    yield "vertex2", (base, inverse(v))
    for name in ("shared", "quarter", "quincunx"):
        z = encode(base, q, name)
        yield name, decode(z, name)
        yield name + "32", decode(packed4(z, name), name)
    for name in SCALES:
        yield name + "32", packed(base, q, name)


def scenes():
    data = HERE.parents[2] / "docs/assets"

    def photo(name):
        # Fixed luma-like one-channel test (Pillow ITU-R 601-2 conversion).
        return np.array(Image.open(data / (name + ".jpg")).convert("L"), float)[
            :768, :1344
        ]

    a, b = photo("alpine_golden"), photo("tokyo_neon")
    yield "photos", a, b
    y, x = np.indices(a.shape)

    # Rectangular facades and moving lights are fixed layers, not a port
    # of the time-dependent shader. Parameters are generated from a seed.
    def wall(seed):
        rng = np.random.default_rng(seed)
        z = (
            35
            + 92 * y / a.shape[0]
            + 90 * np.exp(-((x - 925) ** 2 + (y - 245) ** 2) / 1e5)
        )
        for w in [67, 104, 154]:
            for i in range(-w, 1344, w):
                l = i + rng.integers(w // 4)
                h = rng.integers(w, 702)
                roi = z[h:, max(0, l) : max(0, i + w - 4)]
                yy, xx = np.indices(roi.shape)
                val = rng.integers(15, 90)
                lit = rng.random((80, 30))[yy // 13, xx // 9] > 0.51
                roi[:] = (
                    val
                    + 145 * lit * ((yy % 13 > 4) & (xx % 9 > 3))
                    + 75 * (xx % 39 == 0)
                )
                roi[:2] = 240
        return np.clip(np.rint(z), 0, 255)

    yield "facades", wall(907), wall(922)
    rng = np.random.default_rng(454887)

    def ui():
        z = np.full_like(a, 232.0)
        for i, j in np.ndindex(4, 6):
            t = i * 192 + int(rng.integers(7, 26))
            l = j * 224 + int(rng.integers(6, 20))
            z[t : t + 155, l : l + 193] = rng.integers(30, 220)
            z[t + 10 : t + 59, l + 15 : l + 64] = 245
            for k in range(t + 76, t + 145, 11):
                z[
                    k : k + int(rng.integers(1, 6)), l + 15 : l + rng.integers(68, 179)
                ] = 245
        return z

    yield "cards", ui(), ui()
    for tag, z in [
        ("slant", ((5 * x + 3 * y) % 67 < 26)),
        ("checker", (x // 32 + y // 32) % 2),
        ("within", (x // 16 + y // 16) % 2),
    ]:
        yield tag, 255.0 * z, 255.0 * (1 - z)


def masks(shape, n=32):
    i, j = np.indices(shape)
    y, x = i / shape[0], j / shape[1]
    t = np.arange(n)[:, None, None] * (2 * np.pi / n)
    dist = np.hypot((x - 0.5 - 0.3 * np.sin(t)) * 1.65, y - 0.5 - 0.32 * np.cos(2 * t))
    q = np.clip(
        0.5 + (np.cos(13 * dist - 3 * t) + 0.45 * np.sin(11 * y + 2 * t)) / 1.04, 0, 1
    )
    yield "wipe", 2 * q * q * (3 - 2 * q) - 1
    yield "random", np.random.default_rng(98731).choice([-1.0, 1.0], (n, *shape))
    yield "checker", np.cos(t) * (-1.0) ** (i + j)
    yield "constant", np.cos(t) * np.ones(shape)


def metrics(delta, row):
    z = blur(delta, row)
    rms = np.mean(z * z) ** 0.5
    if len(z) > 1:
        dt = z[1:] - z[:-1]
        return rms, abs(z).max(), np.mean(dt * dt) ** 0.5, abs(dt).max()
    return rms, abs(z).max(), "", ""


def run(w, tag, a, b, seq, kernels):
    m, q = moments(a, b)
    choices0 = list(choices(m, q))
    for style, masks0 in seq:
        # Independently check a dense interpolation at a nontrivial pose.
        r = masks0[len(masks0) // 5]
        assert np.max(abs(local(m, q, r) - direct(a, b, r))) < 1e-9
        phi = np.array([corners(r) for r in masks0])
        for method, (u, v) in choices0:
            delta = u - m + np.einsum("tijk,ijk->tjk", phi, v - q)
            for s, row in kernels:
                rms, peak, drms, dpeak = metrics(delta, row)
                if method in ("corner32", "walsh32", "vertex32"):
                    assert peak <= float(choose(method[:-2], 32)[1]) + 1e-8
                w.writerow([tag, style, len(masks0), s, method, rms, peak, drms, dpeak])


def main():
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        [
            "scene",
            "mask",
            "frames",
            "sigma",
            "method",
            "rms",
            "peak",
            "delta_rms",
            "delta_peak",
        ]
    )
    k = [(s, row) for family, s, row in spectra() if family == "fit5p4"]
    for tag, a, b in scenes():
        run(w, tag, a, b, masks(tuple(n // S for n in a.shape)), k)
    for s, row in k:
        for method in ("quarter", "quincunx", "shared"):
            a, b, r = worst(row, method, (1, 1))
            run(w, "attack", a, b, [(method, r[None])], [(s, row)])


if __name__ == "__main__":
    main()
