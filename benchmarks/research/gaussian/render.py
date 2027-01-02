"""Render an opaque photo to a new PNG using the opt-in CPU prototypes."""

from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

from bench import Runner


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument(
        "build", type=Path, help="Directory containing run.dylib from build.sh"
    )
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--sigma", type=int, required=True, choices=range(16, 97, 16))
    parser.add_argument(
        "--method",
        default="guard",
        choices=("precise", "thin", "guard", "guard3", "dual", "default", "fast"),
    )
    args = parser.parse_args()
    if args.out.suffix.lower() != ".png":
        parser.error("Choose a new .png output")
    with Image.open(args.source) as photo:
        if max(photo.size) > 8192 or min(photo.size) < 2:
            parser.error("Each dimension must be between 2 and 8192")
        x = np.array(photo.convert("RGBA"))
    if not np.all(x[:, :, 3] == 255):
        parser.error(
            "Use an opaque image. This demo processes encoded bytes without alpha premultiplication."
        )
    y = np.empty_like(x)
    run, params, drop = Runner(args.build).bind(args.method, args.sigma, x, y)
    try:
        if run(*params):
            raise RuntimeError("Native apply failed")
    finally:
        drop(params[0])
    with args.out.open("xb") as f:
        Image.fromarray(y).save(f, format="PNG")
    print(args.out, sha256(y).hexdigest())


if __name__ == "__main__":
    main()
