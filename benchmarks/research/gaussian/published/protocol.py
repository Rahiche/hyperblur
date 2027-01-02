"""Definitions shared by scoring, timings, validation and the opt-in renderer."""

import csv
import random
import sys
from hashlib import sha256
from pathlib import Path
from time import perf_counter_ns as now

import bench
import numpy as np
from run import Apps

from compare_cpu import IDS, Rivals, radii
from inputs import NAMES, photo

REFINE = (
    "trace",
    "strip",
    "wide",
    "quick",
    "extended",
    "dot",
    "plain4",
    "skip16",
    "skip8",
    "skip8fast",
    "coarse",
    "narrow",
    "lsDot",
    "lsStrip",
    "lsSmall",
    "lsFast",
)
SEEDS = (37219, 55783)
BASE = ("default", "precise", "balanced3", "rim", "tier3")
MAIN = BASE + (
    "strip",
    "wide",
    "quick",
    "extended",
    "dot",
    "plain4",
    "lsStrip",
    "lsDot",
    "vyv2f",
    "vyv5",
    "dct3f",
    "dct5f",
    "dct8",
    "dct10",
    "dct12",
    "fftd11",
)
REUSE = ("rim", "tier3", "strip", "wide", "dct8", "dct10", "fftd11")
OTHER = ("rim", "tier3", "strip", "wide", "quick", "lsStrip", "dct8", "dct10", "fftd11")
CONTROL = (
    "strip",
    "dot",
    "wide",
    "quick",
    "extended",
    "skip16",
    "skip8",
    "skip8fast",
    "coarse",
    "narrow",
    "plain4",
    "lsDot",
    "lsStrip",
    "lsSmall",
    "lsFast",
    "fftd12",
    "fftf11",
    "vyv3",
    "dct3",
    "dct5",
    "dct9",
    "dct16",
)
STRESS = (
    "precise",
    "tier3",
    "strip",
    "wide",
    "quick",
    "lsStrip",
    "dct8",
    "dct10",
    "fftd11",
)
METHODS = {
    "main": MAIN,
    "reuse": REUSE,
    "width": OTHER,
    "stress": STRESS,
    "control": CONTROL,
    "validation": OTHER,
    "train": (
        "strip",
        "lsStrip",
        "wide",
        "narrow",
        "lsSmall",
        "quick",
        "tier3",
        "dct9",
        "dct10",
        "fftd11",
    ),
}
TRIALS = {"main": 5, "reuse": 3, "width": 3, "stress": 3, "control": 3}
JAVA = ("builtIn", "accurate", "micro")


def inputs(group):
    if group in ("main", "reuse"):
        yield NAMES, 3840, 2160, 64
    elif group == "width":
        for s in (32, 96):
            yield ("library", "duck"), 1920, 1080, s
    elif group == "stress":
        yield ("half", "checker", "noise", "border"), 1920, 1080, 64
    elif group == "control":
        yield ("city", "mountain"), 1920, 1080, 64
    elif group == "train":
        for line in Path("train.sha256").read_text().splitlines():
            yield ("train" + Path(line.split()[1]).stem,), 0, 0, 64
    elif group == "validation":
        for line in Path("val.sha256").read_text().splitlines():
            yield ("val" + Path(line.split()[1]).stem,), 0, 0, 64
    else:
        raise ValueError(group)


def get(d, name, w, h):
    if name.startswith("train"):
        from PIL import Image

        f = d / "train" / (name[5:] + ".jpg")
        assert sha256(f.read_bytes()).hexdigest() in Path("train.sha256").read_text()
        return np.array(Image.open(f).convert("RGBA"))
    if name in NAMES or name.startswith("val"):
        return photo(d, name, w, h)
    return bench.load(d, name, w, h)


class All:
    def __init__(self, d):
        self.new = bench.Runner(d)
        self.controls = Apps(d / "controls")
        self.rivals = Rivals(d)

    def job(self, m, s, x, y):
        if m in REFINE:
            h, w, _ = x.shape
            assert (
                x.flags.c_contiguous
                and y.flags.c_contiguous
                and not np.shares_memory(x, y)
            )
            q = self.new.create(w, h, s, REFINE.index(m))
            if not q:
                raise ValueError((w, h, m, s))
            return (
                self.new.apply,
                (q, x.ctypes.data, x.strides[0], y.ctypes.data, y.strides[0], None),
                self.new.drop,
            )
        if m in IDS or m.startswith("fft"):
            return self.rivals.job(m, s, x, y)
        return self.controls.job(m, s, x, y)

    def run(self, m, s, x, y):
        f, p, drop = self.job(m, s, x, y)
        stat = np.zeros(5, np.int32)
        try:
            if f(*p):
                raise RuntimeError
            if m in REFINE:
                self.new.stats(p[0], stat.ctypes.data)
        finally:
            drop(p[0])
        return stat


def timed(d, group, seed):
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        (
            "scene",
            "w",
            "h",
            "sigma",
            "method",
            "trial",
            "position",
            "ms",
            "apply_ms",
            "sha",
        )
    )
    rng = random.Random(seed)
    apps = All(d)
    entries = list(inputs(group))
    rng.shuffle(entries)
    for scenes, w, h, s in entries:
        radii(s)
        names = list(scenes)
        imgs = {name: get(d, name, w, h) for name in names}
        x = imgs[names[0]]
        y = np.empty_like(x)
        methods = list(METHODS[group])
        n = TRIALS[group]
        prepared = {}
        if group == "reuse":
            prepared = {m: apps.job(m, s, x, y) for m in methods}
        expected = {}
        for trial in range(-2, n):
            rng.shuffle(names)
            rng.shuffle(methods)
            pos = 0
            for m in methods:
                for name in names:
                    x = imgs[name]
                    if prepared:
                        f, p, _ = prepared[m]
                        q = (p[0], x.ctypes.data, *p[2:])
                        t = t0 = now()
                        code = f(*q)
                        t1 = end = now()
                    else:
                        t = now()
                        f, p, drop = apps.job(m, s, x, y)
                        t0 = now()
                        code = f(*p)
                        t1 = now()
                        drop(p[0])
                        end = now()
                    if code:
                        raise RuntimeError
                    _ = int(y[pos % h, trial % w, 1])
                    if trial in (-2, n - 1):
                        digest = sha256(y).hexdigest()
                        assert expected.setdefault((name, m), digest) == digest, (
                            name,
                            m,
                            trial,
                        )
                    if trial >= 0:
                        z.writerow(
                            [
                                name,
                                w,
                                h,
                                s,
                                m,
                                trial,
                                pos,
                                (end - t) / 1e6,
                                (t1 - t0) / 1e6,
                                expected[name, m],
                            ]
                        )
                    pos += 1
                sys.stdout.flush()
        for f, p, free in prepared.values():
            free(p[0])


if __name__ == "__main__":
    timed(Path(sys.argv[1]), sys.argv[2], int(sys.argv[3]))
