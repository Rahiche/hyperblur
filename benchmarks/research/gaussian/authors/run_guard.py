import ctypes as ct

import bench
import numpy as np
from compare_cpu import Rivals, bind


def photo(t, name):
    return np.fromfile(t / (name + ".rgba"), np.uint8).reshape(2160, 3840, 4)


class Run:
    def __init__(self, t, b):
        self.new = bench.Runner(t / "guard")
        self.old = bench.Runner(b)
        self.planar_dir = t / "planar"
        self.fft = Rivals(b)
        self.ass = bind(
            ct.CDLL(str(t / "ass.dylib")),
            "ass_frame",
            ct.c_int,
            ct.c_void_p,
            ct.c_void_p,
            ct.c_int,
            ct.c_int,
            ct.c_int,
            ct.c_double,
        )

    def apply(self, x, y, s, mode, stats=None):
        h, w, _ = x.shape
        if mode.startswith("ass"):
            assert not self.ass(x.ctypes.data, y.ctypes.data, w, h, int(mode[3:]), s)
            return
        if mode == "fft":
            f, p, drop = self.fft.job("fftd11", s, x, y)
            f(*p)
            drop(p[0])
            return
        if mode.isdigit() and int(mode) >= 50:
            if not hasattr(self, "edge"):
                self.edge = bench.Runner(self.planar_dir.parent / "edge")
            a = self.edge
        elif mode.isdigit() and int(mode) >= 46:
            if not hasattr(self, "normalized"):
                self.normalized = bench.Runner(self.planar_dir.parent / "normalized")
            a = self.normalized
        elif mode.isdigit() and int(mode) >= 42:
            if not hasattr(self, "boost"):
                self.boost = bench.Runner(self.planar_dir.parent / "boost")
            a = self.boost
        elif mode.isdigit() and int(mode) >= 32:
            if not hasattr(self, "planar"):
                self.planar = bench.Runner(self.planar_dir)
            a = self.planar
        else:
            a = self.old if mode == "old" else self.new
        p = a.create(w, h, s, 13 if mode == "old" else int(mode))
        assert p
        a.apply(p, x.ctypes.data, 4 * w, y.ctypes.data, 4 * w, None)
        a.stats(p, stats.ctypes.data)
        a.drop(p)
        redo = (
            stats[4] == -1
            if mode != "old"
            else (
                stats[4]
                or stats[0] >= w * h // 8192 + 30
                or stats[1] >= w * h // 2048 + 120
            )
        )
        if redo:
            stats[4] = -1
            self.apply(x, y, s, "fft")
