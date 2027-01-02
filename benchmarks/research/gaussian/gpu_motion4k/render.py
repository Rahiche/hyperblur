"""One opaque SDR frame through the Metal lab, with a lossless PNG output."""

import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

from quality import device

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--sigma", type=float, default=64)
parser.add_argument("--method", help="Explicit lab kernel name, for example splat32_rt or mps")
args = parser.parse_args()
if args.output.exists() or args.output.suffix.lower() != ".png":
    parser.error("Choose a new .png destination")
if not 20 <= args.sigma <= 128:
    parser.error("Supported sigma is 20 through 128. The measured range was 32 through 96.")
method = args.method or ("splat16Three_rt" if args.sigma < 48 else "splatTwo_rt")
with Image.open(args.source) as im:
    x = np.array(ImageOps.exif_transpose(im).convert("RGBA"))
h, w = x.shape[:2]
if x[:, :, 3].min() != 255:
    parser.error("This lab expects opaque pixels")
with device(w, h, args.sigma, [method]) as run:
    [(name, pixels)] = run(x)
Image.fromarray(pixels).save(args.output)
print(f"{name} • {w} × {h} • σ{args.sigma:g} • {args.output}")
