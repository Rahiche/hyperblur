"""Rank eight-read patterns by leakage from periodic detail under motion."""

import numpy as np


def pattern(args):
    a, b, p, *d = args
    y, x, i = np.mgrid[:4, :8, :8]
    s = (
        ((x & 1) * d[0])
        ^ ((y & 1) * d[1])
        ^ ((x >> 1 & 1) * d[2])
        ^ ((x >> 2) * d[3])
        ^ ((y >> 1) * d[4])
    )
    j = np.array(p)[i] ^ s

    def sub(k, code, phase):
        return 2 * k + ((k ^ phase ^ (code >> (k // 2))) & 1)

    return sub(i, a, y), sub(j, b, x)


def candidates(limit):
    rng = np.random.default_rng(1023)
    for _ in range(limit):
        a, b, x, y = rng.integers(8, size=4).tolist()
        p = rng.permutation(8).tolist()
        # Retain a spread in both axes at the 8x8 sub-tile scale.
        c, d = rng.choice(np.arange(1, 8), size=2, replace=False).tolist()
        e = rng.choice([v for v in range(1, 8) if v not in [c, d, c ^ d]]).item()
        yield a, b, p, x, y, c, d, e


def run(limit):
    # Sinusoid frequencies in cycles per physical pixel. Include checker
    # fundamentals and their harmonics, common rational slopes and exact
    # cyclic frequencies of the selection mask. No photographs in the fit.
    f = np.unique(
        np.r_[1 / (2 * np.arange(2, 15)), 1 / np.arange(3, 16), np.arange(1, 33) / 64]
    )
    fy, fx = np.meshgrid(f, f)
    fx = np.r_[fx.ravel(), fx.ravel()]
    fy = np.r_[fy.ravel(), -fy.ravel()]
    # The measured checker translates horizontally. Penalize the motion
    # energy of both orientations and the first three diagonal harmonics.
    extra = np.array(
        [
            (a, b)
            for x, y in [(3, 5), (5, 3)]
            for a in [1 / (2 * x), 3 / (2 * x)]
            for b in [1 / (2 * y), -1 / (2 * y)]
        ]
        + [(3 * i / 37, 5 * i / 37) for i in range(1, 4)]
    )
    fx = np.r_[fx, extra[:, 0]]
    fy = np.r_[fy, extra[:, 1]]
    # Mean squared response over all coarse output phases. A tone at f
    # gains a phase of 32*f cycles between adjacent input tiles.
    k = np.arange(-5.5, 6)
    w = np.exp(-0.5 * (k / 1.95) ** 2)
    w /= w.sum()

    def factors(f, n):
        omega = np.fft.fftfreq(n)[None, :] + 32 * f[:, None]
        h = sum(wi * np.cos(2 * np.pi * t * omega) for t, wi in zip(k, w))
        return h**2

    gain = (factors(fx, 8)[:, None, :] * factors(fy, 4)[:, :, None]).reshape(
        len(fx), 32
    )
    # Remove frequencies the blur already rejects at every mask harmonic.
    keep = gain.max(1) > 0.02
    keep[-len(extra) :] = True
    gain = gain[keep]
    fx, fy = fx[keep], fy[keep]
    lookup = np.exp(
        4j
        * np.pi
        * (np.arange(256)[:, None] % 16 * fx + np.arange(256)[:, None] // 16 * fy)
    )
    scale = (np.cos(np.pi * fx) * np.cos(np.pi * fy)) ** 2
    speed = np.sin(np.pi * fx) ** 2 + np.sin(np.pi * fy) ** 2
    best = np.inf
    top = []
    for it, args in enumerate(candidates(limit)):
        u, v = pattern(args)
        z = lookup[u + 16 * v].mean(axis=2)
        a = np.abs(np.fft.fft2(z, axes=(0, 1)).reshape(32, -1) / 32) ** 2
        power = (gain * a.T).sum(axis=1) * scale
        score = (power**3 * (0.5 + speed)).mean() ** (1 / 3) + power.max() * 0.1
        probe = power[-len(extra) :]
        motion = probe[:2].sum() + probe[4:6].sum() + 0.3 * probe[8:].sum()
        score += motion * 0.5
        top.append((score, it, args))
        if score < best:
            best = score
            print(it, round(float(score), 7), args, flush=True)
    for score, it, args in sorted(top)[:12]:
        print(it, round(float(score), 7), args)


if __name__ == "__main__":
    run(4096)
