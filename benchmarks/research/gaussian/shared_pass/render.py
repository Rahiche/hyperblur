"""One-shot render of an opaque image to a new PNG with the profile detector."""

import sys
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

base = Path(__file__).resolve().parent.parent
sys.path.extend(str(base / p) for p in ("authors", "published", "challenge", "."))
from compare_cpu import radii

from match import Library


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("source", type=Path)
    parser.add_argument("target", type=Path)
    parser.add_argument("--sigma", type=int, choices=[32, 48, 64, 80, 96], default=64)
    parser.add_argument(
        "--method",
        choices=["hb", "hbDot", "grid110", "gridDot110", "same7", "same8"],
        default="hb",
    )
    args = parser.parse_args()
    if args.target.exists() or args.target.suffix.lower() != ".png":
        parser.error("Choose a new PNG destination.")
    if args.method.startswith("grid") and args.sigma != 64:
        parser.error("The reduced DCT comparison uses sigma 64.")
    with Image.open(args.source) as im:
        if min(im.size) < 2 or max(im.size) > 8192:
            parser.error("Both dimensions must be in [2,8192].")
        x = np.array(im.convert("RGBA"))
    if np.any(x[:, :, 3] != 255):
        parser.error("Use an opaque source.")
    a = Library(args.work, args.work / "previous", args.work / "pass/upgrade")
    y = np.empty_like(x)
    st = np.zeros(5, np.int32)
    a.call(x, y, args.sigma, "p12_" + args.method, st, radii(args.sigma))
    with args.target.open("xb") as f:
        Image.fromarray(y).save(f, format="PNG")
    print(
        sha256(y).hexdigest(),
        args.target,
        "FFT rerender" if st[4] < 0 else "sparse correction",
    )


if __name__ == "__main__":
    main()
