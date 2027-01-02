"""Fetch public originals into the test scratch space only. Use center crops without rescaling."""

import hashlib
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote

import numpy as np
from PIL import Image

SOURCES = {
    "peaks": "Fronalpstock_big.jpg",
    "skyline": "Manhattan_Skyline_-_panoramio.jpg",
    "kyoto": "Kyoto_Yuhisai_Koudoukan_japanese_garden-c.JPG",
    "neon": "DZ6_1745_Night_market_alley_lined_with_colorful_food_stalls_and_empty_sidewalk_seating_lit_by_neon_signs_and_warm_lanterns.jpg",
}


def read(d, name):
    p = d / (name + ".jpg")
    im = Image.open(p)
    w, h = im.size
    assert w >= 3840 and h >= 2160
    x, y = (w - 3840) // 2, (h - 2160) // 2
    return np.array(im.crop((x, y, x + 3840, y + 2160)).convert("RGBA"))


def fetch(d):
    d.mkdir(exist_ok=True, parents=True)
    for name, file in SOURCES.items():
        addr = hashlib.md5(file.encode()).hexdigest()
        url = (
            "https://upload.wikimedia.org/wikipedia/commons/"
            + addr[0]
            + "/"
            + addr[:2]
            + "/"
            + quote(file)
        )
        p = d / (name + ".jpg")
        if not p.is_file():
            print(url, file=sys.stderr)
            subprocess.run(
                [
                    "curl",
                    "--max-time",
                    "60",
                    "--retry",
                    "1",
                    "-fLsS",
                    "-o",
                    str(p) + ".part",
                    url,
                ],
                check=True,
            )
            Path(str(p) + ".part").rename(p)
        print(
            name,
            Image.open(p).size,
            hashlib.sha256(p.read_bytes()).hexdigest(),
            hashlib.sha256(read(d, name)).hexdigest(),
            url,
            flush=True,
        )


if __name__ == "__main__":
    fetch(Path(sys.argv[1]))
