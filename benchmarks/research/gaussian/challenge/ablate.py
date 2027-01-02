"""Separate binary for the fixed-lattice controls. Same photos, new interleaved visits."""

import csv
import sys
from pathlib import Path

import numpy as np

import measure
from run import NEW, Apps

EXTRA = ("fine", "fine3", "symRim3", "symRim")
METHODS = (
    "precise",
    "balRim",
    "balanced3",
    "progRim",
    "centerRim",
    "center3",
    "rim",
    "tier3",
    "single",
    *EXTRA,
)


class Trial(Apps):
    def __init__(self, d):
        super().__init__(d / "trial")
        self.out = {}

    def job(self, m, s, x, y):
        f, args, drop = super().job(m, s, x, y)
        if m == "precise":
            return f, args, drop
        # Native profile slots for reduction, coarse passes, X expansion, perimeter, Y pack.
        # Used only during the separate stage profile.
        if self.profile:
            buf = np.zeros(6)
            self.out[(m, args[0])] = buf
            args = (*args[:-1], buf.ctypes.data)
        return f, args, drop

    profile = False


def stages(d, z, seed):
    import random
    from hashlib import sha256

    rng = random.Random(seed)
    z.writerow(
        [
            "scene",
            "method",
            "trial",
            "reduce",
            "filter1",
            "filter2",
            "expand",
            "boundary",
            "pack",
            "sha",
        ]
    )
    names = list(measure.photos.SOURCES)
    images = {k: measure.frame(d, k, 3840, 2160) for k in names}
    y = np.empty_like(images[names[0]])
    methods = list(METHODS[1:])
    test = Trial(d)
    test.profile = True
    jobs = {m: test.job(m, 64, images[names[0]], y) for m in methods}
    for i in range(-2, 7):
        rng.shuffle(names)
        rng.shuffle(methods)
        for m in methods:
            f, p, drop = jobs[m]
            for k in names:
                status = f(p[0], images[k].ctypes.data, *p[2:])
                assert status is None
                _ = int(y[i, 0, 0])
                if i >= 0:
                    z.writerow(
                        [
                            k,
                            m,
                            i,
                            *test.out[m, p[0]],
                            sha256(y).hexdigest()[:24] if i == 6 else "",
                        ]
                    )
    for _, args, drop in jobs.values():
        drop(args[0])


if __name__ == "__main__":
    NEW.extend(EXTRA)
    measure.Apps = Trial
    measure.MODES["native"] = (METHODS, 7, ("once",))
    d = Path(sys.argv[1])
    z = csv.writer(sys.stdout, lineterminator="\n")
    if sys.argv[2] == "quality":
        measure.score(d, "native", z)
    elif sys.argv[2] == "profile":
        stages(d, z, 37403)
    else:
        measure.timing(d, "native", int(sys.argv[2]), z)
