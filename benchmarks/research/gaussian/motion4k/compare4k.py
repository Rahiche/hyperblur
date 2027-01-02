"""Independent launches. Warm and timed calls are fresh one-shot blurs."""

import csv
import random
import sys
import time
from hashlib import sha256
from pathlib import Path

import numpy as np
from photos import read

from speed import Lab

scenes = ["road", "station", "stream", "kingfisher", "london", "nebula"]
variants = [
    "default",
    "a_8_16",
    "a_4_8",
    "a_4_16",
    "ass0",
    "ass384",
    "c_4_4_-8",
    "c_4_16_8",
    "c_4_16_-8",
    "c_2_16_-8",
]


def bench(t, b, m, out, gallery, seed, n, methods):
    lab = Lab(t, b, m, out)
    rng = random.Random(seed)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow("scene trial width height sigma method ms digest".split())
    photos = scenes.copy()
    rng.shuffle(photos)
    for photo in photos:
        base = read(gallery, photo)
        for w, h, s in [(3840, 2160, 64), (1920, 1080, 32)]:
            y = np.empty((h, w, 4), np.uint8)
            j, i = (2160 - h) // 2, (3840 - w) // 2
            for trial in range(-2, n):
                x = np.roll(base, (trial + 2) * 3, axis=1)[j : j + h, i : i + w].copy()
                rng.shuffle(methods)
                for name in methods:
                    start = time.perf_counter_ns()
                    lab.apply(x, y, s, name)
                    ms = (time.perf_counter_ns() - start) / 1e6
                    writer.writerow(
                        [photo, trial, w, h, s, name, ms, sha256(y).hexdigest()]
                    )
                sys.stdout.flush()


if __name__ == "__main__":
    bench(
        *map(Path, sys.argv[1:6]),
        int(sys.argv[6]),
        int(sys.argv[7]),
        sys.argv[8:] or variants.copy(),
    )
