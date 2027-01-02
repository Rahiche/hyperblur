import sys
from pathlib import Path

import numpy as np
import scipy.ndimage as nd

from fixtures import prior


def scores(x, s):
    t = np.array([1.0])
    for _ in range(6):
        t = np.convolve(t, np.ones(4) / 4)
    f = nd.convolve1d(x.astype(np.float32), t, axis=1, mode="nearest")[:, ::4]
    f = nd.convolve1d(f, t, axis=0, mode="nearest")[::4]
    n = s // 4
    g = np.pad(f, ((0, (-len(f)) % n), (0, (-f.shape[1]) % n)), mode="edge")
    v = g.reshape(len(g) // n, n, g.shape[1] // n, n)
    dx = abs(np.diff(v.mean(axis=1), n=2, axis=2))
    dy = abs(np.diff(v.mean(axis=3), n=2, axis=1))
    a = dx.mean(axis=2)
    b = dy.mean(axis=1)
    e = np.maximum(a, b)
    z = nd.uniform_filter(e, 3, mode="nearest")
    return e, z


def run(d):
    for s, k, (x, i, j, r) in prior(d):
        _, z = scores(x[:, :, 0], s)
        u, v = i // s, j // s
        print(
            s,
            k,
            "m",
            round(z.max()),
            "center",
            round(z[v, u]),
            "cut",
            *[
                round(z[v + dy, u + dx])
                for dx, dy in [(5, 0), (-5, 0), (0, -5), (0, 5)]
            ],
        )
    for name in (d / "names").read_text().split():
        x = np.fromfile(d / (name + ".rgba"), np.uint8).reshape(2160, 3840, 4)
        for s in [64, 32, 96]:
            _, z = scores(x[:, :, 0], s)
            print(
                name,
                s,
                "max",
                round(z.max()),
                "percentiles",
                np.percentile(z, [50, 90, 99]).round(1),
            )


if __name__ == "__main__":
    run(Path(sys.argv[1]))
