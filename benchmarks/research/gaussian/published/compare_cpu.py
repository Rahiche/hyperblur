import ctypes as ct
import functools

import numpy as np

IDS = {
    "vyv2f": 1,
    "vyv3": 2,
    "vyv5": 3,
    "dct3f": 10,
    "dct5f": 11,
    "dct3": 12,
    "dct5": 13,
    "dct8": 14,
    "dct10": 15,
    "dct12": 16,
    "dct16": 17,
    "dct24": 18,
    "dct32": 19,
    "dct9": 20,
}


@functools.cache
def radii(s):
    # For each order, minimize total squared error to the target including
    # discarded tails. Expansion on exactly [-r,r] by an orthogonal projection.
    j = np.arange(-5 * s, 5 * s + 1)
    g = np.exp(-0.5 * (j / s) ** 2)
    g /= g.sum()
    k = np.arange(1, 33)
    vals = []
    for r in range(s * 2 + 1, 5 * s + 1):
        sub = g[5 * s - r : 5 * s + r + 1]
        n = 2 * r + 1
        v = np.cos((2 * np.pi / n) * np.outer(k, np.arange(-r, r + 1))) @ sub
        # The native kernels are normalized so the DC gain is one.
        mass = sub.sum()
        vals.append(
            (1 - 2 * mass) / n + (2 / n) * (1 / mass**2 - 2 / mass) * np.cumsum(v**2)
        )
    return np.argmin(vals, axis=0) + s * 2 + 1


def desc(m, s):
    if m.startswith("fft"):
        return 60 + int(m[3] == "d"), int(m[4:])
    i = IDS[m]
    if i < 10:
        return i, 0
    k = int(m[3:].rstrip("f"))
    return i, int(radii(s)[k - 1])


def bind(lib, name, result, *args):
    f = getattr(lib, name)
    f.restype = result
    f.argtypes = args
    return f


class Rivals:
    def __init__(self, home):
        self.lib = ct.CDLL(str((home / "rivals.dylib").resolve()))
        p = ct.c_void_p
        self.make = bind(self.lib, "make", p, *([ct.c_int] * 5))
        self.run = bind(self.lib, "run_filter", None, p, p, p)
        self.release = bind(self.lib, "destroy", None, p)

    def job(self, m, s, x, y):
        assert x.flags.c_contiguous and y.flags.c_contiguous
        h, w, _ = x.shape
        id, v = desc(m, s)
        plan = self.make(w, h, s, id, v)
        if not plan:
            raise ValueError((w, h, m, s, v))
        return self.run, (plan, x.ctypes.data, y.ctypes.data), self.release
