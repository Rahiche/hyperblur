"""Render a new opaque PNG with the Studio Accurate prototype."""

from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path

import numpy as np
from bench import Runner
from compare_cpu import Rivals
from PIL import Image


def main():
    p = ArgumentParser(description=__doc__)
    p.add_argument("work", type=Path)
    p.add_argument("src", type=Path)
    p.add_argument("dest", type=Path)
    p.add_argument("--sigma", type=int, choices=(32, 48, 64, 80, 96), default=64)
    a = p.parse_args()
    if a.dest.suffix.lower() != ".png" or a.dest.exists():
        p.error("Choose a new PNG destination.")
    with Image.open(a.src) as im:
        if min(im.size) < 2 or max(im.size) > 8192:
            p.error("Use dimensions in [2,8192].")
        x = np.array(im.convert("RGBA"))
    if not np.all(x[:, :, 3] == 255):
        p.error("An opaque image is required.")
    runner = Runner(a.work / "edge")
    h, w, _ = x.shape
    y = np.empty_like(x)
    st = np.zeros(5, np.int32)
    plan = runner.create(w, h, a.sigma, 55)
    if not plan:
        raise RuntimeError("Plan creation failed")
    try:
        runner.apply(plan, x.ctypes.data, 4 * w, y.ctypes.data, 4 * w, None)
        runner.stats(plan, st.ctypes.data)
    finally:
        runner.drop(plan)
    if st[4] < 0:
        f, args, release = Rivals(a.work / "previous").job("fftd11", a.sigma, x, y)
        f(*args)
        release(args[0])
        print("Dense corrections. Recomputed the frame using the double FFT.")
    with a.dest.open("xb") as out:
        Image.fromarray(y).save(out, format="PNG")
    print(sha256(y).hexdigest(), a.dest)


if __name__ == "__main__":
    main()
