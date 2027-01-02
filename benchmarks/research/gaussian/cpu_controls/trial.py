import csv
import ctypes as c
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from photos import read
from run_guard import photo
from speed import Lab
from study import render, steps


class Methods(Lab):
    def __init__(self, t, b, m, out, v):
        super().__init__(t, b, m, out)
        lib = c.CDLL(str(v / "test.dylib"))
        f = lib.test_filter
        f.argtypes = [
            c.c_void_p,
            c.c_void_p,
            c.c_int,
            c.c_int,
            c.c_double,
            c.c_int,
            c.c_int,
        ]
        f.restype = c.c_int
        self.func = f
        self.direct = lib.direct
        self.direct.argtypes = f.argtypes
        self.direct.restype = c.c_int
        self.n = 1

    def apply(self, x, y, s, label):
        if not str(label).isdigit():
            return super().apply(x, y, s, label)
        assert (
            x.shape == y.shape
            and x.flags.c_contiguous
            and y.flags.c_contiguous
            and x.dtype == y.dtype == np.uint8
            and x.shape[2] == 4
            and y.flags.writeable
            and not np.shares_memory(x, y)
        )
        h, w = x.shape[:2]
        ret = (self.direct if int(label) >= 200 else self.func)(
            x.ctypes.data, y.ctypes.data, w, h, s, int(label), self.n
        )
        if ret:
            raise ValueError(ret, w, h, s, label)


def verify(app):
    rng = np.random.default_rng(141331)
    calls = 0
    for w, h, s in [
        (64, 67, 24),
        (3840, 2160, 64),
        (1920, 1080, 32),
        (800, 544, 40.1),
        (1280, 720, 96),
    ]:
        x = rng.integers(0, 256, (h, w, 4), np.uint8)
        x[:, :, 3] = 255
        for n in [1, 4]:
            app.n = n
            for smooth in [0, 100]:
                label = "s" if smooth else "r"
                ref = render(app, x, s, "p%d_%s_4_16_-8" % (n, label))
                for mode in [smooth, smooth + 35]:
                    y = render(app, x, s, str(mode))
                    assert np.array_equal(y, ref), (w, h, s, n, mode, np.sum(y != ref))
                    calls += 1
    print(calls, "random-frame exact checks against earlier binary passed")


def speed(app, t, gallery, seed, its, methods, n, which, log):
    log.writerow("scene width height sigma n rep order method ms digest".split())
    app.n = n
    rng = random.Random(seed)
    scenes = (
        ["library", "neon", "duck", "skyline", "peaks", "kyoto"]
        if which == "development"
        else ["kingfisher", "london", "road", "station", "stream", "nebula"]
    )
    rng.shuffle(scenes)
    for scene in scenes:
        base = photo(t, scene) if which == "development" else read(gallery, scene)
        sizes = [(3840, 2160, 64), (1920, 1080, 32)]
        if which == "screen":
            sizes = [(3840, 2160, 64)]
        for w, h, s in sizes:
            y = np.empty((h, w, 4), np.uint8)
            j, i = (2160 - h) // 2, (3840 - w) // 2
            for rep in range(-2, its):
                x = np.roll(base, -7 * (rep + 2), axis=1)[j : j + h, i : i + w].copy()
                rng.shuffle(methods)
                for order, mode in enumerate(methods):
                    t0 = time.perf_counter_ns()
                    app.apply(x, y, s, mode)
                    elapsed = time.perf_counter_ns() - t0
                    # Randomized frames. All destination bytes are consumed outside timing.
                    log.writerow(
                        [
                            scene,
                            w,
                            h,
                            s,
                            n,
                            rep,
                            order,
                            mode,
                            elapsed * 1e-6,
                            sha256(y).hexdigest(),
                        ]
                    )
                sys.stdout.flush()


def main():
    t, b, m, out, gallery, v = map(Path, sys.argv[1:7])
    task = sys.argv[7]
    app = Methods(t, b, m, out, v)
    methods = sys.argv[8:]
    log = csv.writer(sys.stdout, lineterminator="\n")
    if task == "check":
        verify(app)
    elif task == "steps":
        log.writerow("sigma method phase sigma_est midpoint".split())
        for s in [32, 40, 64, 96]:
            steps(app, t, s, methods, log)
    elif task in ("patterns", "width", "photos"):
        import stress

        stress.Lab = lambda *a: app
        stress.test(t, b, m, out, gallery, task, methods)
    elif task == "time":
        seed, its, n = map(int, methods[:3])
        speed(app, t, gallery, seed, its, methods[4:], n, methods[3], log)
    else:
        raise ValueError(task)


if __name__ == "__main__":
    main()
