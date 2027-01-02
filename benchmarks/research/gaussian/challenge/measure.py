"""Full-frame timing and fresh, independent scoring. Invoke via replay.sh."""

import csv
import random
import sys
from hashlib import sha256
from pathlib import Path
from time import perf_counter_ns as now

import bench
import numpy as np
from quality import direct, metrics, oracle

import photos
from run import NEW, Apps

SHORT = ("precise", "thin", "guard", "balRim", "balanced3", "progRim", "rim", "tier3")
FULL = SHORT + (
    "default",
    "guard3",
    "knotFast",
    "symMixed",
    "yRim",
    "centerRim",
    "single",
    "center3",
)
MODES = {
    "native": (FULL, 7, ("reuse", "once")),
    "stress": (SHORT + ("centerRim",), 13, ("reuse", "once")),
    "width": (SHORT, 5, ("reuse", "once")),
    "controls": (tuple(NEW) + ("guard", "thin", "precise"), 5, ("reuse",)),
    "test": (SHORT, 5, ("reuse",)),
}


def groups(d, g):
    if g == "test":
        for name, *_ in bench.items("berkeley"):
            yield [name], 0, 0, [64]
    elif g == "controls":
        yield ["city", "mountain"], 3840, 2160, [64]
    elif g == "width":
        yield ["skyline", "kyoto"], 1920, 1080, [16, 32, 48, 64, 80, 96]
    elif g == "stress":
        yield ["noise", "border", "half", "checker", "flat"], 3840, 2160, [64]
    elif g == "native":
        yield list(photos.SOURCES), 3840, 2160, [64]
    else:
        raise ValueError(g)


def frame(d, name, w, h):
    if name not in photos.SOURCES:
        return bench.load(d, name, w, h)
    x = photos.read(d, name)
    assert sha256(x).hexdigest() in Path("photos.txt").read_text()
    i = (2160 - h) // 2
    j = (3840 - w) // 2
    return x[i : i + h, j : j + w].copy()


def timing(d, g, seed, z):
    apps = Apps(d)
    rng = random.Random(seed)
    z.writerow(
        ["scene", "w", "h", "sigma", "method", "scope", "trial", "order", "ms", "sha"]
    )
    methods, n, scope = MODES[g]
    sets = list(groups(d, g))
    rng.shuffle(sets)
    for scenes, w, h, widths in sets:
        images = {name: frame(d, name, w, h) for name in scenes}
        x = images[scenes[0]]
        h, w = x.shape[:2]
        y = np.empty_like(x)
        rng.shuffle(widths)
        for s in widths:
            jobs = [(m, k) for m in methods for k in scope]
            prepared = {m: apps.job(m, s, x, y) for m in methods}
            expected = {}
            for i in range(-2, n):
                rng.shuffle(jobs)
                rng.shuffle(scenes)
                for j, (m, k) in enumerate(jobs):
                    for pos, name in enumerate(scenes):
                        x = images[name]
                        if k == "once":
                            tick = now()
                            f, p, free = apps.job(m, s, x, y)
                            code = f(*p)
                            free(p[0])
                            elapsed = now() - tick
                        else:
                            f, p, _ = prepared[m]
                            params = (p[0], x.ctypes.data, *p[2:])
                            tick = now()
                            code = f(*params)
                            elapsed = now() - tick
                        if code:
                            raise RuntimeError(code)
                        _ = int(y[(i + 4) % h, j % w, 2])
                        if i in (-2, n - 1):
                            digest = sha256(y).hexdigest()[:24]
                            assert expected.setdefault((name, m), digest) == digest, (
                                g,
                                s,
                                name,
                                m,
                            )
                        if i >= 0:
                            z.writerow(
                                [
                                    name,
                                    w,
                                    h,
                                    s,
                                    m,
                                    k,
                                    i,
                                    j * len(scenes) + pos,
                                    round(elapsed * 1e-6, 6),
                                    expected[name, m],
                                ]
                            )
                sys.stdout.flush()
            for _, p, free in prepared.values():
                free(p[0])


def score(d, g, z):
    apps = Apps(d)
    z.writerow(
        [
            "scene",
            "w",
            "h",
            "sigma",
            "method",
            "sha",
            "psnr",
            "rmse",
            "edge",
            "peak",
            "miss",
            "outer",
            "p99",
            "alpha_peak",
            "probe",
            "edge_queries",
            "secondary",
            "dense",
            "first",
            "limit",
            "diff_precise",
        ]
    )
    for scenes, w, h, widths in groups(d, g):
        for name in scenes:
            x = frame(d, name, w, h)
            H, W = x.shape[:2]
            y = np.empty_like(x)
            opaque = np.all(x[:, :, 3] == 255)
            for s in widths:
                src = x[:, :, :3] if opaque else x
                ref = oracle(src, s)
                rows = np.linspace(0, H - 1, 17, dtype=int)
                cols = np.linspace(0, W - 1, 19, dtype=int)
                gap = np.max(abs(ref[np.ix_(rows, cols)] - direct(src, s, rows, cols)))
                assert gap < 1e-9
                methods = MODES[g][0]
                for m in ["precise"] + [v for v in methods if v != "precise"]:
                    y.fill(73)
                    f, p, free = apps.job(m, s, x, y)
                    if f(*p):
                        raise RuntimeError
                    counts = apps.counts(m, p[0])
                    free(p[0])
                    if m == "precise":
                        base = y.copy()
                    if opaque:
                        assert np.all(y[:, :, 3] == 255)
                    err = 0.0 if opaque else abs(y[:, :, 3] - ref[:, :, 3]).max()
                    z.writerow(
                        [
                            name,
                            W,
                            H,
                            s,
                            m,
                            sha256(y).hexdigest()[:24],
                            *metrics(y[:, :, :3], ref[:, :, :3]),
                            err,
                            gap,
                            *counts,
                            (y != base).sum(),
                        ]
                    )
                sys.stdout.flush()


if __name__ == "__main__":
    d = Path(sys.argv[1])
    z = csv.writer(sys.stdout, lineterminator="\n")
    if sys.argv[3] == "quality":
        score(d, sys.argv[2], z)
    else:
        timing(d, sys.argv[2], int(sys.argv[3]), z)
