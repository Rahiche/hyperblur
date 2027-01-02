"""Independent source-space check of every native RGB disagreement in the short list."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np

from measure import SHORT, Apps, frame, photos


def verify(d, out):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["scene", "y", "x", "channel", "reference"] + list(SHORT))
    with (out / "quality_native.csv").open() as f:
        expected = {(r["scene"], r["method"]): r for r in csv.DictReader(f)}
    apps = Apps(d)
    offsets = np.arange(-320, 321)
    g = np.exp(-0.5 * (offsets / 64.0) ** 2)
    g /= g.sum()
    for name in photos.SOURCES:
        x = frame(d, name, 3840, 2160)
        outputs = []
        different = np.zeros(x.shape, bool)
        for m in SHORT:
            y = np.empty_like(x)
            f, args, drop = apps.job(m, 64, x, y)
            code = f(*args)
            drop(args[0])
            if code:
                raise RuntimeError
            assert sha256(y).hexdigest()[:24] == expected[name, m]["sha"]
            if outputs:
                different |= y != outputs[0]
            outputs.append(y)
        iy, ix, ic = np.nonzero(different)
        for row, col, ch in zip(iy, ix, ic):
            assert ch != 3
            y0, y1 = max(0, row - 320), min(2159, row + 320)
            x0, x1 = max(0, col - 320), min(3839, col + 320)
            a = np.bincount((row + offsets).clip(0, 2159) - y0, weights=g)
            b = np.bincount((col + offsets).clip(0, 3839) - x0, weights=g)
            crop = x[y0 : y1 + 1, x0 : x1 + 1, ch]
            v = a @ (crop.astype(np.float64) @ b)
            writer.writerow(
                [name, row, col, ch, v, *[i[row, col, ch] for i in outputs]]
            )


if __name__ == "__main__":
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
