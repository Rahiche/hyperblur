import bench
import numpy as np

NEW = [
    "knot",
    "mixed",
    "vertical",
    "both",
    "bothBare",
    "saferY",
    "fit",
    "sym",
    "symPair",
    "balanced",
    "balanced3",
    "progRim",
    "symY",
    "symY3",
    "noEdge",
    "quick",
    "pair",
    "center",
    "centerRim",
    "tier",
    "narrow",
    "rim",
    "tier3",
    "single",
    "symMixed",
    "balRim",
    "center3",
    "yRim",
    "knotFast",
]


class Apps:
    def __init__(self, d):
        self.orig = bench.Runner(d)
        self.new = bench.Runner(d / "current")

    def job(self, m, s, x, y):
        if m in NEW:
            idx = NEW.index(m)
            r = self.new
            h, w, _ = x.shape
            if (
                x.shape != y.shape
                or x.dtype != np.uint8
                or y.dtype != np.uint8
                or not x.flags.c_contiguous
                or not y.flags.c_contiguous
                or np.shares_memory(x, y)
            ):
                raise ValueError("Provide distinct contiguous RGBA8 arrays")
            if x.shape[2] != 4:
                raise ValueError("Expected four channels")
            q = r.create(w, h, s, idx)
            if not q:
                raise ValueError(m)
            return (
                r.apply,
                (q, x.ctypes.data, x.strides[0], y.ctypes.data, y.strides[0], None),
                r.drop,
            )
        return self.orig.bind(m, s, x, y)

    def counts(self, m, p):
        n = np.zeros(5, np.int32)
        if m not in bench.NATIVE:
            (self.new if m in NEW else self.orig).stats(p, n.ctypes.data)
        return n
