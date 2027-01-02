import csv
import ctypes as c
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import bind
from engine import Engine, photo
from study import compare, steps


class Lab(Engine):
    def __init__(self, t, b, m, out):
        super().__init__(t, b, m)
        i, p = c.c_int, c.c_void_p
        self.call = bind(
            c.CDLL(str(out / "cascade.dylib")),
            "cascade",
            i,
            p,
            p,
            i,
            i,
            c.c_double,
            i,
            i,
            i,
            i,
        )
        if (out / "parallel.dylib").exists():
            lib = c.CDLL(str(out / "parallel.dylib"))
            self.fair = bind(lib, "fair", i, p, p, i, i, c.c_double, i, i, i)
            self.assplanes = bind(lib, "assplanes", i, p, p, i, i, c.c_double, i)

    def apply(self, x, y, s, label):
        n = 1
        if label.startswith("p"):
            worker, label = label.split("_", 1)
            n = int(worker[1:])
            assert (
                x.flags.c_contiguous
                and y.flags.c_contiguous
                and x.shape == y.shape
                and x.dtype == y.dtype == np.uint8
                and x.ndim == 3
                and x.shape[2] == 4
                and y.flags.writeable
                and not np.shares_memory(x, y)
            )
            h, w = x.shape[:2]
            args = (x.ctypes.data, y.ctypes.data, w, h, s)
            if label == "ass0":
                code = self.assplanes(*args, n)
                assert not code
                return
            if label == "default":
                label = "a_16_16" if s == 64 else "a_8_8"
            if label.startswith("a_"):
                code = self.fair(*args, *map(int, label.split("_")[1:]), n)
                assert not code
                return
        if not label.startswith(("c_", "f_", "t_", "q_", "v_", "r_", "s_")):
            return super().apply(x, y, s, label)
        assert (
            x.flags.c_contiguous
            and y.flags.c_contiguous
            and x.shape == y.shape
            and x.dtype == y.dtype == np.uint8
            and x.ndim == 3
            and x.shape[2] == 4
            and y.flags.writeable
            and not np.shares_memory(x, y)
        )
        h, w = x.shape[:2]
        code = self.call(
            x.ctypes.data,
            y.ctypes.data,
            w,
            h,
            s,
            *map(int, label.split("_")[1:]),
            "cftqvrs".index(label[0]) + 10 * (n - 1),
        )
        assert not code


def run(t, b, m, out, seed, n, methods):
    lab = Lab(t, b, m, out)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    rng = random.Random(seed)
    if n < 0:
        if n == -1:
            wr.writerow(
                "scene sigma method frame rgb_rmse rgb_peak mean_bias peak_bias motion_rms motion_peak".split()
            )
            for s in [32, 64]:
                compare(lab, t, s, methods, wr)
        else:
            wr.writerow("sigma method phase sigma_est midpoint".split())
            for s in [32, 64]:
                steps(lab, t, s, methods, wr)
        return
    wr.writerow("scene trial width height sigma method ms digest".split())
    for w, h, s in [(3840, 2160, 64), (1920, 1088, 32)]:
        y = np.empty((h, w, 4), np.uint8)
        for scene in ["library", "neon", "skyline", "duck"]:
            image = photo(t, scene)
            for trial in range(-2, n):
                x = np.roll(image, (trial + 2) * 3, axis=1)
                if w != 3840:
                    x = x[536:1624, 960:2880].copy()
                rng.shuffle(methods)
                for name in methods:
                    start = time.perf_counter_ns()
                    lab.apply(x, y, s, name)
                    duration = (time.perf_counter_ns() - start) / 1e6
                    wr.writerow(
                        [scene, trial, w, h, s, name, duration, sha256(y).hexdigest()]
                    )
                sys.stdout.flush()


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:5]), int(sys.argv[5]), int(sys.argv[6]), sys.argv[7:])
