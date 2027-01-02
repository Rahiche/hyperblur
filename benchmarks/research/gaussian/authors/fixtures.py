"""Reproduce prior witnesses plus independent variants at new phases."""

import importlib.util
import math
import sys
from pathlib import Path

import numpy as np


def model(d):
    spec = importlib.util.spec_from_file_location("model7", d / "model7.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def fixture(
    s, limits, axis, kind, low=5, high=250, dist=1.0e-5, invert=False, orient=0
):
    (l, d) = limits
    ax, ay = axis
    px, py = ax[0], ay[0]
    u, v = ax[kind], ay[kind]
    k = np.outer(ay[2], ax[2])
    residual = np.outer(v, u) - k
    if orient == 1:
        residual = np.outer(ay[2], u) - k
    if orient == 2:
        residual = np.outer(v, ax[2]) - k
    a = np.where(residual > 0.0, float(high), float(low))
    if invert:
        a = 255.0 - a
    value = ay[2] @ a @ ax[2]
    remain = np.floor(value) + 0.5 + dist * (1 if invert else -1) - value
    for i in np.argsort(-k.ravel()):
        if abs(remain) < 1.0e-10 or k.flat[i] < 1.0e-13:
            break
        if abs(remain) < 0.5 * k.flat[i]:
            continue
        t = np.clip(np.round(remain / k.flat[i]), -a.flat[i], 255 - a.flat[i])
        remain -= t * k.flat[i]
        a.flat[i] += t
    stride = math.lcm(d, s // 4)
    shift = ((l + max(px, py)) // stride + 1) * stride
    n = ((shift + l + 16) // 16) * 16
    x = np.full((n, n, 4), 115, np.uint8)
    x[shift - l : shift + l + 1, shift - l : shift + l + 1, 0] = a
    x[:, :, 3] = 255
    return x, shift + px, shift + py, float(ay[2] @ a @ ax[2])


def prior(d):
    m = model(d)
    for s in range(32, 97, 16):
        rows, l, spacing = m.model(s, True)
        a = max(rows, key=lambda t: abs(t[1] - t[2]).sum())
        for kind in [1, 3]:
            yield s, kind, fixture(s, (l, spacing), (a, a), kind)


def describe(x, s):
    import scipy.ndimage as nd

    t = np.array([1.0])
    for i in range(6):
        t = np.convolve(t, np.ones(4) / 4)
    f = nd.convolve1d(x.astype(np.float32), t, axis=1, mode="nearest")[:, ::4]
    f = nd.convolve1d(f, t, axis=0, mode="nearest")[::4]
    n = s // 4
    g = np.pad(f, ((0, (-len(f)) % n), (0, (-f.shape[1]) % n)), mode="edge")
    v = g.reshape(len(g) // n, n, g.shape[1] // n, n)
    dx = abs(np.diff(v.mean(axis=1), axis=2))
    dy = abs(np.diff(v.mean(axis=3), axis=1))
    return np.maximum(dx.sum(axis=2), dy.sum(axis=1)), np.maximum(
        dx.max(axis=2), dy.max(axis=1)
    )


if __name__ == "__main__":
    d = Path(sys.argv[1])
    for s, k, (x, i, j, r) in prior(d):
        a, b = describe(x[:, :, 0], s)
        print(
            s,
            k,
            "max",
            a.max(),
            b.max(),
            "center",
            a[j // s, i // s],
            b[j // s, i // s],
            "avg",
            np.percentile(a, [50, 80, 95]),
        )
    for name in (d / "names").read_text().split():
        x = np.fromfile(d / (name + ".rgba"), np.uint8).reshape(2160, 3840, 4)
        a, b = describe(x[:, :, 0], 64)
        print(
            name,
            "max",
            a.max(),
            b.max(),
            "avg",
            np.percentile(a, [50, 80, 95, 99, 99.9]),
        )
