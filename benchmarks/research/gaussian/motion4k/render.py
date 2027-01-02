"""Standalone macOS arm64 prototype. Opaque RGB input. Output is lossless PNG."""

import argparse
import ctypes as c
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("build", type=Path)
    p.add_argument("source", type=Path)
    p.add_argument("output", type=Path)
    p.add_argument("--sigma", type=float, default=64)
    p.add_argument(
        "--smooth",
        action="store_true",
        help="use triangular weights to protect against grid-aligned shimmer",
    )
    p.add_argument("--tasks", type=int, choices=[1, 2, 4, 8], default=4)
    args = p.parse_args()
    if not 24 <= args.sigma <= 96:
        p.error("Use a large blur, sigma 24 to 96 pixels.")
    if args.output.exists():
        p.error("Output already exists. Choose another filename.")
    im = ImageOps.exif_transpose(Image.open(args.source)).convert("RGBA")
    if im.getextrema()[3] != (255, 255):
        p.error("Only opaque images supported.")
    w, h = im.size
    if min(w, h) < 32 or max(w, h) > 16384:
        p.error("Supported dimensions are 32 to 16384.")
    x = np.pad(np.asarray(im), ((0, 0), (0, (-w) % 16), (0, 0)), mode="edge")
    y = np.empty_like(x)
    lib = c.CDLL(str(args.build.resolve() / "cascade.dylib"))
    f = lib.cascade
    f.argtypes = [c.c_void_p, c.c_void_p, c.c_int, c.c_int, c.c_double] + [c.c_int] * 4
    f.restype = c.c_int
    mode = 10 * (args.tasks - 1) + 5 + int(args.smooth)
    if f(x.ctypes.data, y.ctypes.data, x.shape[1], h, args.sigma, 4, 16, -8, mode):
        p.error("Unsupported geometry.")
    img = Image.fromarray(np.ascontiguousarray(y[:, :w])).convert("RGB")
    with args.output.open("xb") as output:
        img.save(output, format="PNG")
    print("Decoded RGBA SHA-256", sha256(img.convert("RGBA").tobytes()).hexdigest())


if __name__ == "__main__":
    main()
