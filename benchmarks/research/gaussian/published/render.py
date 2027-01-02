"""Opt-in CPU prototype. Only opaque byte images, separate output, no in-place use."""

import argparse
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

from fallback import dispatch
from protocol import All


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("directory", type=Path)
    p.add_argument("source", type=Path)
    p.add_argument("output", type=Path)
    p.add_argument("--sigma", type=int, choices=[32, 48, 64, 80, 96], required=True)
    p.add_argument(
        "--method",
        choices=[
            "fallback",
            "strip",
            "wide",
            "quick",
            "lsStrip",
            "dot",
            "fftd11",
            "dct9",
            "dct8",
            "dct10",
            "rim",
            "tier3",
            "precise",
        ],
        default="fallback",
    )
    args = p.parse_args()
    if args.output.suffix.lower() != ".png":
        p.error("Output must be a new PNG")
    with Image.open(args.source) as im:
        if max(im.size) > 8192 or min(im.size) < 2:
            p.error("Dimensions must be between 2 and 8192")
        x = np.array(im.convert("RGBA"))
    if not np.all(x[:, :, 3] == 255):
        p.error("Supply an opaque image")
    y = np.empty_like(x)
    if args.method == "fallback":
        if dispatch(All(args.directory), args.sigma, x, y):
            print("Reached work limit. Recomputed with FP64 FFT.")
    else:
        All(args.directory).run(args.method, args.sigma, x, y)
    with args.output.open("xb") as f:
        Image.fromarray(y).save(f, format="PNG")
    print(args.output, sha256(y).hexdigest())


if __name__ == "__main__":
    main()
