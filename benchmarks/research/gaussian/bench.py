"""Single-thread CPU benchmark and public test data. Run from this directory."""

import csv
import ctypes as c
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
S = (16, 32, 48, 64, 96)
CUSTOM = (
    "stream",
    "thin",
    "bare",
    "dual",
    "guard",
    "guard3",
    "scalarTest",
    "variance",
    "degree3",
    "only8",
    "only4",
    "normalEdge",
    "noEdge",
)
NATIVE = ("default", "fast", "fitted", "precise")
CORE = (
    "precise",
    "stream",
    "thin",
    "bare",
    "dual",
    "guard",
    "guard3",
    "default",
    "fast",
)
STRESS = ("noise", "border", "period", "half", "knife", "comb", "checker", "flat")


class Runner:
    def __init__(self, path):
        self.home = Path(path)
        self.lib = c.CDLL(str(self.home.resolve() / "run.dylib"))
        i, p, t = c.c_int, c.c_void_p, c.c_size_t

        def bind(name, out, *args):
            f = getattr(self.lib, name)
            f.restype = out
            f.argtypes = args
            return f

        self.create = bind("build", p, i, i, i, i)
        self.drop = bind("release", None, p)
        self.apply = bind("run", None, p, p, i, p, i, p)
        self.stats = bind("counters", None, p, p)
        self.plan = bind(
            "hyperblur_plan_create_ex", i, i, i, c.c_double, i, c.POINTER(p)
        )
        self.free = bind("hyperblur_plan_destroy", None, p)
        self.run = bind("hyperblur_apply", i, p, p, t, p, t)
        self.backend = bind("hyperblur_plan_backend", c.c_char_p, p)

    def bind(self, name, s, x, y):
        h, w, _ = x.shape
        assert (
            y.shape == x.shape
            and x.dtype == y.dtype == np.uint8
            and x.strides[1:] == y.strides[1:] == (4, 1)
        )
        assert min(x.strides[0], y.strides[0]) >= w * 4
        args = x.ctypes.data, x.strides[0], y.ctypes.data, y.strides[0]
        if name in NATIVE:
            q = c.c_void_p()
            code = self.plan(w, h, s, NATIVE.index(name), c.byref(q))
            if code:
                raise RuntimeError(code)
            assert self.backend(q) in (b"area-neon", b"precise-neon", b"fitted")
            return (self.run, (q, *args), self.free)
        q = self.create(w, h, s, CUSTOM.index(name))
        if not q:
            raise RuntimeError("Invalid plan")
        return (self.apply, (q, *args, None), self.drop)


def load(home, name, w=0, h=0):
    if name.startswith("kodim"):
        b = home / "kodak" / (name + ".png")
        assert sha256(b.read_bytes()).hexdigest() in (HERE / "kodak.sha256").read_text()
    elif name.startswith("bsds"):
        b = home / "berkeley" / (name[4:] + ".jpg")
        assert (
            sha256(b.read_bytes()).hexdigest() in (HERE / "berkeley.sha256").read_text()
        )
    elif name in ("city", "mountain"):
        b = (
            HERE.parents[2]
            / "docs/assets"
            / ("tokyo_neon.jpg" if name == "city" else "alpine_golden.jpg")
        )
    else:
        y, x = np.indices((h, w), dtype=np.int32)
        rng = np.random.default_rng(228811)
        if name == "noise":
            return rng.integers(256, size=(h, w, 4), dtype=np.uint8)
        if name == "border":
            z = np.zeros((h, w, 4), np.uint8)
            z[0] = z[:, -1] = 255
            z[-1, :, 1] = z[:, 0, 2] = 255
            z[1:-1, 1:-1, 3] = np.arange(1, w - 1) % 256
            return z
        if name == "flat":
            return np.full((h, w, 4), 255, np.uint8)
        if name == "half":
            v = 127 + ((x + y) % 2)
        if name == "checker":
            v = 255 * ((x + y) % 2)
        if name == "period":
            v = 255 * (((3 * x + 2 * y) % 17) < 5)
        if name == "comb":
            v = 255 * ((x % 32) == 0)
        if name == "knife":
            v = 255 * (x >= (w // 2 + (y - h // 2) // 3))
        return np.stack([v, np.flip(v, 0), 255 - v, np.full_like(v, 255)], 2).astype(
            np.uint8
        )
    image = Image.open(b).convert("RGB")
    if w:
        image = image.resize((w, h), Image.Resampling.LANCZOS)
    return np.array(image.convert("RGBA"))


def items(group):
    if group == "kodak":
        for i in range(1, 25):
            yield (f"kodim{i:02}", 0, 0, S)
    elif group == "berkeley":
        for line in (HERE / "berkeley.sha256").read_text().splitlines():
            yield "bsds" + Path(line.split()[1]).stem, 0, 0, S
    elif group == "extra":
        for n in ("mountain", "city"):
            yield n, 1344, 864, S
            yield n, 1920, 1080, (16, 64, 96)
            yield n, 3840, 2160, (16, 64, 96)
        yield "city", 1279, 721, (32, 80)
        yield "kodim12", 1344, 864, S
        yield "kodim19", 1344, 864, S
    elif group == "stress":
        for n in STRESS:
            yield n, 767, 509, (16, 64, 96)
    elif group == "control":
        for n in ("city", "mountain"):
            yield n, 1344, 864, S
    elif group == "rotate":
        for n in ("kodim04", "kodim08", "kodim16", "kodim22"):
            for w, h in ((1344, 864), (1920, 1080), (3840, 2160)):
                yield n, w, h, (16, 64, 96)
    else:
        raise ValueError(group)


def configs(group):
    if group == "berkeley":
        return ("precise", "thin", "bare", "guard", "guard3", "default")
    if group == "control":
        return NATIVE + CUSTOM
    if group == "rotate":
        return CORE
    return CORE + ("fitted",) if group != "stress" else CORE


def run_group(r, g, seed, n):
    rng = random.Random(seed)
    cases = [(name, w, h, s) for name, w, h, sigmas in items(g) for s in sigmas]
    rng.shuffle(cases)
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "seed",
            "scene",
            "width",
            "height",
            "sigma",
            "method",
            "trial",
            "order",
            "ms",
            "digest",
            "edge_queries",
            "edge_direct",
            "edge_dense",
            "rechecks",
            "limit",
            "prepare_ms",
        ]
    )
    methods = list(configs(g))
    clock = time.perf_counter_ns
    for scene, w, h, s in cases:
        x = load(r.home, scene, w, h)
        h, w = x.shape[:2]
        y = np.empty_like(x)
        handles = {}
        prep = {}
        snap = {}
        rng.shuffle(methods)
        for m in methods:
            a = clock()
            handles[m] = r.bind(m, s, x, y)
            prep[m] = (clock() - a) * 1e-6
        for trial in range(-2, n):
            rng.shuffle(methods)
            for order, m in enumerate(methods):
                func, args, _ = handles[m]
                start = clock()
                status = func(*args)
                ms = (clock() - start) * 1e-6
                if status:
                    raise RuntimeError(status)
                # A call into a separately compiled dylib writes the entire external
                # output. Read unpredictable elements, also hash the full first/last.
                if trial == -2 or trial == n - 1:
                    digest = sha256(y).hexdigest()[:24]
                    if trial == -2:
                        snap[m] = digest
                    else:
                        assert snap[m] == digest
                if trial < 0:
                    continue
                checks = np.zeros(5, np.int32)
                if m in CUSTOM:
                    r.stats(args[0], checks.ctypes.data)
                z.writerow(
                    [
                        seed,
                        scene,
                        w,
                        h,
                        s,
                        m,
                        trial,
                        order,
                        round(ms, 6),
                        snap[m],
                        *checks,
                        round(prep[m], 6),
                    ]
                )
                _ = int(y[rng.randrange(h), rng.randrange(w), 0])
        if w % 8 == 0 and "stream" in snap:
            assert snap["stream"] == snap["precise"], (scene, s)
        if g == "control":
            assert snap["dual"] == snap["normalEdge"]
            assert snap["guard3"] == snap["scalarTest"]
        for _, args, drop in handles.values():
            drop(args[0])
        sys.stdout.flush()


if __name__ == "__main__":
    _, directory, group, seed, n = sys.argv
    run_group(Runner(directory), group, int(seed), int(n))
