"""Test beyond the selected pixel. Each case varies red alone, with constant GBA."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from quality import oracle

from run_guard import Run
from variants import variants

sets = {
    "newweak": (-897431, 20),
    "fresh": (35759819, 20),
    "held": (918473, 24),
    "weak": (-764577, 8),
    "variants": (736673, 18),
}


def run(t, b, r):
    a = Run(t, b)
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "group",
            "sigma",
            "width",
            "height",
            "source",
            "x",
            "y",
            "reference",
            "actual",
            "target_wrong",
            "diff",
            "peak",
            "first",
            "enhanced",
        ]
    )
    known = set()
    for name, (seed, n) in sets.items():
        checks = {
            i["sha"]: i
            for i in csv.DictReader((r / (name + ".csv")).read_text().splitlines())
            if i["group"] == "variant" and i["mode"] == "fft"
        }
        assert len(checks) == 5 * n
        for s, k, g, o, l, (x, i, j, v) in variants(t, seed, n):
            h, w, _ = x.shape
            src = sha256(x).hexdigest()
            assert src not in known
            known.add(src)
            row = checks.pop(src)
            assert (i, j, round(v)) == (int(row["x"]), int(row["y"]), int(row["value"]))
            st = np.zeros(5, np.int32)
            y = np.empty_like(x)
            a.apply(x, y, s, (sys.argv[4] if len(sys.argv) > 4 else "47"), st)
            assert np.all(y[:, :, 1:] == x[:, :, 1:]) and np.all(
                x[:, :, 1:] == [115, 115, 255]
            )
            ref = oracle(x[:, :, :1], s)[:, :, 0]
            assert abs(ref[j, i] - v) < 1.0e-9
            gold = np.floor(ref + 0.5).astype(np.uint8)
            diff = int(np.count_nonzero(y[:, :, 0] != gold))
            peak = float(abs(y[:, :, 0] - ref).max())
            out.writerow(
                [
                    name,
                    s,
                    w,
                    h,
                    src,
                    i,
                    j,
                    v,
                    int(y[j, i, 0]),
                    int(round(v) != y[j, i, 0]),
                    diff,
                    peak,
                    st[3],
                    st[4],
                ]
            )
            sys.stdout.flush()
        assert not checks


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:4]))
