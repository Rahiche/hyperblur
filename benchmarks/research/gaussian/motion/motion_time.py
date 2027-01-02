"""Moving test sequence from four further source photos. Timings exclude preparation and verification."""

import csv
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

from engine import Engine


def moving(t, b, m, r, seed, n):
    app = Engine(t, b, m)
    rng = random.Random(seed)
    jobs = ["default", "a_8_16", "a_4_8", "tier3", "ass0", "ass384"]
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow("scene trial width height sigma method ms digest".split())
    for photo in ["kingfisher", "london", "road", "station"]:
        with Image.open(r / "gallery" / (photo + ".jpg")) as im:
            a = (im.width - 3840 - 80) // 2
            j = (im.height - 2160) // 2
            x = np.array(im.crop((a, j, a + 3920, j + 2160)).convert("RGBA"))
        for w, h, s in [(3840, 2160, 64), (1920, 1080, 32)]:
            y = np.empty((h, w, 4), np.uint8)
            for i in range(-2, n):
                k = (i + 2) * 3 + (3840 - w) // 2
                j = (2160 - h) // 2
                v = x[j : j + h, k : k + w].copy()
                rng.shuffle(jobs)
                for label in jobs:
                    start = time.perf_counter_ns()
                    app.apply(v, y, s, label)
                    ms = (time.perf_counter_ns() - start) / 1.0e6
                    wr.writerow([photo, i, w, h, s, label, ms, sha256(y).hexdigest()])
                sys.stdout.flush()


if __name__ == "__main__":
    moving(*map(Path, sys.argv[1:5]), int(sys.argv[5]), int(sys.argv[6]))
