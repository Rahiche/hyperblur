"""Rerender both BSDS splits and the two widths and compare every byte via independent oracle."""

import csv
import os
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from protocol import get, inputs
from quality import oracle

from run_guard import Run


def regression(t, b):
    app = Run(t, b)
    os.chdir("../published")
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "group",
            "name",
            "width",
            "height",
            "sigma",
            "input",
            "reference",
            "actual",
            "diff",
            "peak",
            "enhanced",
        ]
    )
    for group in ("validation", "train", "width"):
        frozen = {
            (row["scene"], int(row["sigma"])): row["nearest_sha"]
            for row in csv.DictReader(
                Path("results/quality_" + group + ".csv").read_text().splitlines()
            )
        }
        for names, w, h, s in inputs(group):
            for name in names:
                x = get(b, name, w, h)
                y = np.empty_like(x)
                st = np.zeros(5, np.int32)
                app.apply(x, y, s, (sys.argv[3] if len(sys.argv) > 3 else "47"), st)
                assert np.all(y[:, :, 3] == 255)
                ref = oracle(x[:, :, :3], s)
                gold = np.full_like(y, 255)
                gold[:, :, :3] = np.floor(ref + 0.5)
                g = sha256(gold).hexdigest()
                assert frozen[name, s] == g
                out.writerow(
                    [
                        group,
                        name,
                        x.shape[1],
                        x.shape[0],
                        s,
                        sha256(x).hexdigest(),
                        g,
                        sha256(y).hexdigest(),
                        int(np.count_nonzero(y != gold)),
                        abs(y[:, :, :3] - ref).max(),
                        st[4],
                    ]
                )
            sys.stdout.flush()


if __name__ == "__main__":
    regression(*(Path(s).resolve() for s in sys.argv[1:3]))
