"""Time the public HyperBlur C ABI alongside OpenCV and optional Blender CPU loops."""

import os

for key in ("OPENBLAS_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "MKL_NUM_THREADS", "OMP_NUM_THREADS"):
    os.environ[key] = "1"
os.environ["OPENCV_OPENCL_RUNTIME"] = "disabled"

import argparse
import csv
import ctypes as ct
import hashlib
import math
import platform
import random
import time
import zipfile
from functools import lru_cache
from pathlib import Path
from statistics import median

import cv2 as cv
import numpy as np

cv.setNumThreads(1)
cv.ocl.setUseOpenCL(False)
DATA = Path(__file__).resolve().parents[2] / "results" / "cpu-photos"
SIGMAS = (16, 32, 48, 64, 96)
# Fixed from the archived calibration, including the faster, lower-fidelity paths.
QUALITY = {"u8": (4, 8, 16, 16, 16), "jpeg": (8, 8, 16, 16, 16)}
FAST = {"u8": ("m8", "m16", "m16", "m32", "m32"), "jpeg": ("r8", "m16", "r16", "r16", "r32")}


def bind(lib, name, result, *args):
    fn = getattr(lib, name)
    fn.restype = result
    fn.argtypes = args
    return fn


class Filters:
    def __init__(self, lib, blender, w, h):
        self.hb = ct.CDLL(str(lib.resolve()))
        ptr, integer, size = ct.c_void_p, ct.c_int, ct.c_size_t
        self.create = bind(
            self.hb,
            "hyperblur_plan_create",
            integer,
            integer,
            integer,
            ct.c_double,
            ct.POINTER(ptr),
        )
        self.apply = bind(self.hb, "hyperblur_apply", integer, ptr, ptr, size, ptr, size)
        self.destroy = bind(self.hb, "hyperblur_plan_destroy", None, ptr)
        self.w = w
        self.h = h
        self.plans = {}
        self.dst = np.empty((h, w, 4), np.uint8)
        self.bgr = np.empty((h, w, 3), np.uint8)
        self.blender = None
        if blender:
            self.blender = bind(
                ct.CDLL(str(blender.resolve())),
                "blender",
                None,
                ptr,
                ptr,
                integer,
                integer,
                ct.c_float,
            )
            self.fin = np.empty((h, w, 4), np.float32)
            self.fout = np.empty_like(self.fin)

    def prepare(self, s):
        plan = ct.c_void_p()
        status = self.create(self.w, self.h, s, ct.byref(plan))
        if status:
            raise RuntimeError(f"HyperBlur create returned {status}")
        self.plans[s] = plan

    def close(self):
        for p in self.plans.values():
            self.destroy(p)
        self.plans.clear()

    def run(self, source, s, method, mode):
        if mode == "jpeg":
            source = cv.imdecode(source, cv.IMREAD_COLOR)
            if not method.startswith("r"):
                source = cv.cvtColor(source, cv.COLOR_BGR2BGRA)
        out = self.dst
        if method == "hyperblur":
            status = self.apply(
                self.plans[s],
                source.ctypes.data,
                source.strides[0],
                out.ctypes.data,
                out.strides[0],
            )
            if status:
                raise RuntimeError(f"HyperBlur apply returned {status}")
        elif method == "blender":
            cv.multiply(source, (1 / 255.0,) * 4, dst=self.fin, dtype=cv.CV_32F)
            self.blender(self.fin.ctypes.data, self.fout.ctypes.data, self.w, self.h, s)
            cv.convertScaleAbs(self.fout, dst=out, alpha=255)
        else:
            if method.startswith("r"):
                out = self.bgr
            opencv(source, s, int(method[1:]), method[0], out)
        return encode(out, 90) if mode == "jpeg" else out


@lru_cache(None)
def kernel(s, t):
    q = math.sqrt((s / t) ** 2 - 1 / 4 + 1 / (12 * t * t))
    return cv.getGaussianKernel(2 * math.ceil(4 * q) + 1, q, cv.CV_32F)


def opencv(src, s, t, variant, dst):
    h, w = src.shape[:2]
    lo = (w // t, h // t)
    if variant == "m":
        mid = src
        while mid.shape[1] > lo[0]:
            mid = cv.resize(mid, None, fx=0.5, fy=0.5, interpolation=cv.INTER_AREA)
    else:
        mid = cv.resize(src, lo, interpolation=cv.INTER_AREA)
    # A physical guard cell preserves the outermost row and column of the source.
    a = cv.copyMakeBorder(mid, 1, 1, 1, 1, cv.BORDER_REPLICATE)
    for edge in [0, -1]:
        a[edge, 1:-1] = cv.resize(src[[edge]], (lo[0], 1), interpolation=cv.INTER_AREA)[0]
        a[1:-1, edge] = cv.resize(src[:, [edge]], (1, lo[1]), interpolation=cv.INTER_AREA)[:, 0]
        a[edge, 0] = src[edge, 0]
        a[edge, -1] = src[edge, -1]
    g = kernel(s, t)
    blurred = cv.sepFilter2D(
        a, cv.CV_32F if variant == "q" else -1, g, g, borderType=cv.BORDER_REPLICATE
    )
    if variant == "q":
        tmp = cv.resize(blurred, (w + 2 * t, h + 2 * t), interpolation=cv.INTER_LINEAR)
        cv.convertScaleAbs(tmp[t:-t, t:-t], dst=dst)
    else:
        cv.resize(blurred[1:-1, 1:-1], (w, h), dst=dst, interpolation=cv.INTER_LINEAR)


def encode(a, quality):
    ok, stream = cv.imencode(".jpg", a, [cv.IMWRITE_JPEG_QUALITY, quality])
    if not ok:
        raise RuntimeError("JPEG encoding failed")
    return stream


def sources(args):
    if args.div2k:
        with zipfile.ZipFile(args.div2k) as archive, (DATA / "manifest.csv").open() as f:
            for row in csv.DictReader(f):
                i = int(row["index"])
                if i < 30 or i >= 30 + args.limit:
                    continue
                name = f"DIV2K_train_HR/{int(row['DIV2K']):04d}.png"
                blob = archive.read(name)
                if hashlib.sha256(blob).hexdigest() != row["source_sha256"]:
                    raise ValueError(f"Incorrect source hash for {name}")
                yield (
                    i,
                    name,
                    cv.imdecode(np.frombuffer(blob, np.uint8), cv.IMREAD_COLOR),
                    row["jpeg_sha256"],
                )
    elif args.images:
        for i, path in enumerate(args.images):
            a = cv.imread(str(path))
            if a is None:
                raise ValueError(f"Cannot read {path}")
            yield i, path.name, a, None
    else:
        rng = np.random.default_rng(431706)
        yield (
            0,
            "synthetic-smoke",
            rng.integers(0, 256, (args.height, args.width, 3), np.uint8),
            None,
        )


def crop(a, w, h):
    if a.shape[0] > a.shape[1]:
        a = cv.rotate(a, cv.ROTATE_90_CLOCKWISE)
    y, x = a.shape[:2]
    scale = max(w / x, h / y)
    if scale > 1:
        a = cv.resize(a, (math.ceil(x * scale), math.ceil(y * scale)), interpolation=cv.INTER_CUBIC)
    top = (a.shape[0] - h) // 2
    left = (a.shape[1] - w) // 2
    return np.ascontiguousarray(a[top : top + h, left : left + w])


def coordinates(n, i):
    return np.unique(np.r_[0, np.arange(i % 7, n, 7), n - 1])


def weights(n, coordinates, s):
    # Full discrete Gaussian evaluated only at the selected output positions.
    dx = np.arange(-5 * s, 5 * s + 1)
    g = np.exp(-0.5 * (dx / s) ** 2)
    rows = np.zeros((len(coordinates), n))
    pos = (coordinates[:, None] + dx).clip(0, n - 1)
    np.add.at(rows, (np.arange(len(rows))[:, None], pos), g / g.sum())
    return rows


def reference(bgr, xs, ys, s):
    h, w = bgr.shape[:2]
    vertical = weights(h, ys, s) @ bgr.reshape(h, -1).astype(np.float64)
    horizontal = weights(w, xs, s)
    return (vertical.reshape(len(ys), w, 3).transpose(0, 2, 1) @ horizontal.T).transpose(0, 2, 1)


def quality(image, ref, xs, ys):
    err = np.abs(image[np.ix_(ys, xs)][:, :, :3] - ref)
    border = np.concatenate((err[0], err[-1], err[:, 0], err[:, -1]))
    mse = (err**2).mean()
    return [
        10 * math.log10(255**2 / mse) if mse else float("inf"),
        np.quantile(err, 0.99),
        err.max(),
        np.sqrt((border**2).mean()),
    ]


def measure(args, filters):
    w, h = args.width, args.height
    modes = ["u8", "jpeg"] if args.mode == "both" else [args.mode]
    for s in SIGMAS:
        filters.prepare(s)
    rows = []
    for i, name, img, expected in sources(args):
        stream = encode(crop(img, w, h), 95)
        if expected and hashlib.sha256(stream).hexdigest() != expected:
            raise ValueError(f"{name} produced different JPEG bytes. Check codec versions.")
        bgr = cv.imdecode(stream, cv.IMREAD_COLOR)
        rgba = cv.cvtColor(bgr, cv.COLOR_BGR2BGRA)
        xs, ys = coordinates(w, i), coordinates(h, i // 7)
        rng = random.Random(721223 + i)
        order = list(SIGMAS)
        rng.shuffle(order)
        for s in order:
            target = reference(bgr, xs, ys, s)
            for mode in modes:
                src = stream if mode == "jpeg" else rgba
                idx = SIGMAS.index(s)
                names = ["hyperblur", f"q{QUALITY[mode][idx]}", FAST[mode][idx]]
                if filters.blender:
                    names.append("blender")
                if not any(r["sigma"] == s and r["mode"] == mode for r in rows):
                    for method in names:
                        filters.run(src, s, method, mode)
                elapsed = {key: [] for key in names}
                errors = {}
                for trial in range(args.repeats):
                    rng.shuffle(names)
                    for method in names:
                        before = time.perf_counter_ns()
                        output = filters.run(src, s, method, mode)
                        elapsed[method].append((time.perf_counter_ns() - before) / 1e6)
                        if trial == args.repeats - 1:
                            if mode == "jpeg":
                                output = cv.imdecode(output, cv.IMREAD_COLOR)
                            if output.shape[:2] != (h, w):
                                raise ValueError("Wrong output size")
                            errors[method] = quality(output, target, xs, ys)
                for method in names:
                    row = {
                        "i": i,
                        "source": name,
                        "mode": mode,
                        "sigma": s,
                        "method": method,
                        "ms": median(elapsed[method]),
                    }
                    row.update(zip(["psnr", "p99", "max", "edge_rmse"], errors[method]))
                    row.update({f"t{k}": v for k, v in enumerate(elapsed[method])})
                    rows.append(row)
    if not rows:
        raise ValueError("No inputs")
    if args.csv:
        with args.csv.open("x", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    print(f"{len({r['i'] for r in rows})} input(s), {w}x{h}, {args.repeats} trials, one worker")
    print("mode sigma method           ms     PSNR     p99   edge RMSE")
    for mode, s, method in sorted({(r["mode"], r["sigma"], r["method"]) for r in rows}):
        batch = [r for r in rows if (r["mode"], r["sigma"], r["method"]) == (mode, s, method)]
        metrics = [median(r[k] for r in batch) for k in ["ms", "psnr", "p99", "edge_rmse"]]
        print(f"{mode:<5} {s:>3}  {method:<11}" + "".join(f"{v:8.3f}" for v in metrics))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--library", type=Path, required=True, help="The built HyperBlur shared library")
    p.add_argument("--blender", type=Path, help="Optional separately built Blender CPU shim")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--images", nargs="+", type=Path, help="Local image files")
    group.add_argument("--div2k", type=Path, help="DIV2K_train_HR.zip")
    p.add_argument("--limit", type=int, default=300, help="First N held-out DIV2K photos")
    p.add_argument("--mode", choices=["u8", "jpeg", "both"], default="both")
    p.add_argument("--repeats", type=int, default=3)
    p.add_argument("--csv", type=Path, help="Path for new per-image measurements")
    args = p.parse_args()
    if not 1 <= args.limit <= 300 or args.repeats < 1:
        p.error("limit must be 1–300 and repeats must be positive")
    args.width, args.height = (1344, 864) if args.images or args.div2k else (384, 288)
    if not (args.images or args.div2k):
        print("Synthetic smoke test only. Use --div2k or --images to measure photos.")
    print(
        f"{platform.system()} {platform.machine()}, OpenCV {cv.__version__}, NumPy {np.__version__}"
    )
    filters = Filters(args.library, args.blender, args.width, args.height)
    try:
        measure(args, filters)
    finally:
        filters.close()


if __name__ == "__main__":
    main()
