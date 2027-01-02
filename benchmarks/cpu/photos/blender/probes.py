# SPDX-License-Identifier: GPL-2.0-or-later
"""Export untimed cross-architecture probes for the isolated Blender CPU loops."""

import argparse
import ctypes as ct
import hashlib
import json
from pathlib import Path

import numpy as np


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    blur = ct.CDLL(str(args.library.resolve())).blender
    blur.argtypes = [ct.c_void_p, ct.c_void_p, ct.c_int, ct.c_int, ct.c_float]
    blur.restype = None
    results = []
    # Use the same two inputs as validate_blender.py. Store a full-buffer hash
    # and a regular grid including the edges in case float outputs differ.
    for w, h in [(384, 288), (1344, 864)]:
        src = np.random.default_rng(912).random((h, w, 4), dtype=np.float32)
        src[: h // 2, : w // 2, :3] = 0.1
        src[:, w // 2 : w // 2 + 6, :3] = 1.0
        src[:4, :, :3] = [1.0, 0.0, 0.4]
        src[:, :3, :3] = [0.0, 1.0, 0.0]
        src[:, :, 3] = 1.0
        xs = np.linspace(0, w - 1, 16, dtype=int)
        ys = np.linspace(0, h - 1, 16, dtype=int)
        dst = np.empty_like(src)
        for sigma in (16, 32, 48, 64, 96):
            blur(src.ctypes.data, dst.ctypes.data, w, h, sigma)
            results.append(
                dict(
                    w=w,
                    h=h,
                    sigma=sigma,
                    source=hashlib.sha256(src).hexdigest(),
                    output=hashlib.sha256(dst).hexdigest(),
                    rgba=dst[np.ix_(ys, xs)].ravel().tolist(),
                )
            )
    with args.output.open("x") as f:
        json.dump(results, f, allow_nan=False, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    main()
