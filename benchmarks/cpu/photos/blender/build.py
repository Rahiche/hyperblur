# SPDX-License-Identifier: GPL-2.0-or-later
"""Build only the optional CPU comparison in an external scratch directory."""

import argparse
import hashlib
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.request import urlopen

HERE = Path(__file__).resolve().parent
PIN = "ce56d95856e49d8ca52185d63195406d96031b11"
FILE = "downsampled_gaussian_blur.cc"
URL = f"https://raw.githubusercontent.com/blender/blender/{PIN}/source/blender/compositor/algorithms/intern/{FILE}"
SHA256 = "d9754461ac20ab8df61253cc8100856f73b19c0d328096fae94396f6a88199d5"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build_dir", type=Path)
    parser.add_argument("--source", type=Path, help="Use an existing copy of the pinned .cc file")
    args = parser.parse_args()
    out = args.build_dir.resolve()
    if args.source:
        data = args.source.read_bytes()
    else:
        with urlopen(URL, timeout=60) as f:
            data = f.read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise SystemExit("Unexpected Blender source digest")
    out.mkdir(parents=True, exist_ok=True)
    (out / FILE).write_bytes(data)
    for name in ("blender.cpp", "GPL-2.0-or-later.txt", "validate_blender.py"):
        shutil.copyfile(HERE / name, out / name)
    subprocess.run([sys.executable, str(HERE / "extract.py")], cwd=out, check=True)
    subprocess.run(
        [
            "clang++",
            "-std=c++20",
            "-O3",
            "-march=native",
            "-ffp-contract=fast",
            "-fPIC",
            "-shared",
            "blender.cpp",
            "-o",
            "blender.so",
        ],
        cwd=out,
        check=True,
    )
    print(out / "blender.so")


if __name__ == "__main__":
    main()
