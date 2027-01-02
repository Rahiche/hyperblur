"""Gaps in a stroke at the three sampled transverse positions. No fitted coefficients."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import radii
from quality import direct

from match import Library
from tune import Experiment


def broken(seed, n, pattern):
    rng = np.random.default_rng(seed)
    for s in range(32, 97, 16):
        cut = 5 * s
        t = np.arange(-cut, cut + 1)
        g = np.exp(-0.5 * (t / s) ** 2)
        g /= g.sum()
        size = 2 * cut + 96
        for i in range(n):
            x, y = (cut + rng.integers(16, 48, 2)).tolist()
            offset = int(rng.integers(-3, 3))
            length = int(rng.integers(1, 5))
            amp = int(rng.integers(145, 241))
            level = int(rng.integers(1, 256 - amp))
            c = i % 3
            im = np.full((size, size, 4), 115, np.uint8)
            im[:, :, 3] = 255
            a = im[:, :, c]
            a.fill(level)
            edge = x + cut + offset
            a[:, edge : edge + length] += amp
            half = int(rng.integers(0, 4))
            if pattern == "periodic":  # remove equal gaps every sigma
                bad = (np.arange(size) - y + half) % s <= 2 * half
            elif pattern == "holes":
                bad = np.zeros(size, bool)
                half = 0
                for z in [
                    -1,
                    1,
                    -1.69062,
                    -1.09680,
                    -0.74786,
                    -0.47279,
                    -0.22988,
                    0,
                    0.22988,
                    0.47279,
                    0.74786,
                    1.09680,
                    1.69062,
                ]:
                    bad[y + round(s * z)] = True
            elif pattern == "three":
                bad = np.zeros(size, bool)
                for center in (y - s, y, y + s):
                    bad[center - half : center + half + 1] = True
            elif pattern == "slant":
                # Irregular fragments, no constraint on sample phase.
                bad = np.repeat(rng.random(size // 8 + 1) < 0.3, 8)[:size]
            elif pattern == "comb":
                interval = s // 4
                bad = (np.arange(size) - y) % interval == 0
            else:
                raise KeyError(pattern)
            a[bad, edge : edge + length] = level
            goal = level + 0.5 + (-1 if i % 2 else 1) * 10.0 ** rng.uniform(-7.3, -5.55)
            remain = (
                goal
                - level
                - amp
                * g[2 * cut + offset : 2 * cut + offset + length].sum()
                * ((~bad[y - cut : y + cut + 1]) @ g)
            )
            for j in range(-10, 11):
                for u in range(-10, 11):
                    w = g[cut + j] * g[cut + u]
                    v = int(np.clip(round(remain / w), -level, 255 - level))
                    a[y + j, x + u] = level + v
                    remain -= v * w
                    if abs(remain) < w / 2:
                        break
                if abs(remain) < w / 2:
                    break
            for u in range(12, cut - 8):
                w = g[cut] * g[cut + u]
                if abs(remain) > 0.5 * w:
                    v = int(np.clip(round(remain / w), -level, 255 - level))
                    a[y, x + u] = level + v
                    remain -= v * w
            if i % 4 >= 2:
                a[:] = 255 - a
                goal = 255 - goal
            if (i // 2) % 2:
                im = im.transpose(1, 0, 2).copy()
                x, y = y, x
            ref = direct(im, s, [y], [x])[0, 0, c]
            assert abs(ref - goal) < 1e-8 and abs(ref - round(ref)) < 0.5 - 1.0e-9
            yield im, s, x, y, c, offset, length, half, amp, ref


def run(t, b, r, pattern, seed, n, labels):
    engine = Experiment(t, b, r)
    enhanced = Library(t, b, r / "upgrade")
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        [
            "scene",
            "sigma",
            "x",
            "y",
            "channel",
            "offset",
            "width",
            "half",
            "amp",
            "reference",
            "sha",
            "method",
            "result",
            "wrong",
            "enhanced",
        ]
    )
    rad = {s: radii(s) for s in range(32, 97, 16)}
    for index, (x, s, i, j, ch, d, w, half, amp, ref) in enumerate(
        broken(seed, n, pattern)
    ):
        y = np.empty_like(x)
        digest = sha256(x).hexdigest()
        for label in labels:
            st = np.zeros(5, np.int32)
            if "_" in label:
                if "grid" in label and s != 64:
                    continue
                enhanced.call(x, y, s, label, st, rad[s])
            elif label in ("hb", "same7", "same8", "grid110"):
                if label == "grid110" and s != 64:
                    continue
                if label == "hb":
                    a = engine.a
                    engine.a = benchOriginal
                engine.call(x, y, s, label, st, rad[s])
                if label == "hb":
                    engine.a = a
            else:
                engine.eval(x, y, s, label, st)
            out = int(y[j, i, ch])
            wr.writerow(
                [
                    index,
                    s,
                    i,
                    j,
                    ch,
                    d,
                    w,
                    half,
                    amp,
                    ref,
                    digest,
                    label,
                    out,
                    int(out != round(ref)),
                    st[4],
                ]
            )
        sys.stdout.flush()


if __name__ == "__main__":
    import bench

    benchOriginal = bench.Runner(Path(sys.argv[1]) / "edge")
    run(
        *map(Path, sys.argv[1:4]),
        sys.argv[4],
        int(sys.argv[5]),
        int(sys.argv[6]),
        sys.argv[7:],
    )
