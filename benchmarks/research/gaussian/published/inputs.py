import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
import photos
from PIL import Image

FRESH = {
    "library": "Library_Congress_October_2016-1.jpg",
    "duck": "Tufted_Duck_09_05_2025_02.jpg",
}
NAMES = tuple(photos.SOURCES) + tuple(FRESH)


def photo(home, name, w=3840, h=2160):
    if name.startswith("val"):
        m = home / "val" / (name[3:] + ".jpg")
        assert sha256(m.read_bytes()).hexdigest() in Path("val.sha256").read_text()
        return np.array(Image.open(m).convert("RGBA"))
    x = photos.read(home, name)
    assert sha256(x).hexdigest() in Path("gallery.txt").read_text()
    y0 = (2160 - h) // 2
    x0 = (3840 - w) // 2
    return x[y0 : y0 + h, x0 : x0 + w].copy()


if __name__ == "__main__":
    photos.SOURCES.update(FRESH)
    photos.fetch(Path(sys.argv[1]))
