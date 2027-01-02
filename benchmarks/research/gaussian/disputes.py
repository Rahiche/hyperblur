"""Recompute every Precise/guard difference in the held-out set by source dots."""

import csv
import gzip
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np

from bench import Runner, items, load
from quality import direct


def main(d, path):
    r = Runner(d)
    with gzip.open(path, "rt") as f:
        hashes = {
            (a["scene"], int(a["sigma"]), a["method"]): a["digest"]
            for a in csv.DictReader(f)
        }
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        ["scene", "sigma", "row", "col", "channel", "guard", "precise", "reference"]
    )
    for name, _, _, strengths in items("berkeley"):
        x = load(r.home, name)
        a, b = np.empty_like(x), np.empty_like(x)
        for s in strengths:
            for m, y in [("guard", a), ("precise", b)]:
                f, p, drop = r.bind(m, s, x, y)
                if f(*p):
                    raise RuntimeError
                drop(p[0])
                assert sha256(y).hexdigest()[:24] == hashes[name, s, m]
            assert np.array_equal(a[:, :, 3], b[:, :, 3])
            iy, ix, ic = np.nonzero(a != b)
            if len(iy) == 0:
                continue
            unique_y, ry = np.unique(iy, return_inverse=True)
            unique_x, rx = np.unique(ix, return_inverse=True)
            u = direct(x[:, :, :3], s, unique_y, unique_x)[ry, rx, ic]
            for i, j, c, v in zip(iy, ix, ic, u):
                z.writerow([name, s, i, j, c, a[i, j, c], b[i, j, c], v])


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
