"""Whole-image independent checks on BSDS500, and all three-gap and eleven-probe failures."""

import csv
import os
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from compare_cpu import radii
from protocol import get, inputs
from quality import oracle

from gaps import broken
from match import Library


def checks(t, b, r):
    current = Library(t, b, r / "upgrade")
    rad = {s: radii(s) for s in range(32, 97, 16)}
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        [
            "scene",
            "width",
            "height",
            "sigma",
            "method",
            "input",
            "reference",
            "sha",
            "diff",
            "max",
            "enhanced",
        ]
    )

    def score(name, x, s, prev=None):
        y = np.empty_like(x)
        ref = oracle(x[:, :, :3], s)
        gold = np.full_like(y, 255)
        gold[:, :, :3] = np.floor(ref + 0.5)
        digest = sha256(gold).hexdigest()
        if prev:
            assert prev == digest
        for label in [
            "base_hb",
            "p12_hb",
            "z12_hb",
            "p12_same7",
            "p12_same8",
            "p12_grid110",
            "z12_grid110",
            "z12_hbDot",
        ]:
            if "grid" in label and s != 64:
                continue
            st = np.zeros(5, np.int32)
            current.call(x, y, s, label, st, rad[s])
            assert y[:, :, 3].min() == 255
            diff = np.count_nonzero(gold != y)
            wr.writerow(
                [
                    name,
                    x.shape[1],
                    x.shape[0],
                    s,
                    label,
                    sha256(x).hexdigest(),
                    digest,
                    sha256(y).hexdigest(),
                    diff,
                    np.abs(y.astype(np.int16) - gold).max(),
                    st[4],
                ]
            )
        sys.stdout.flush()

    for pattern, seed, n in [
        ("three", 356821, 36),
        ("holes", 23131, 36),
        ("holes", 813421, 50),
        ("slant", 165211, 50),
        ("comb", 76461, 50),
    ]:
        src = list(
            csv.DictReader(
                Path("results/end_" + pattern + "_" + str(seed) + ".csv")
                .read_text()
                .splitlines()
            )
        )
        ids = {
            int(a["scene"]): a["sha"]
            for a in src
            if a["method"] == "hb" and int(a["wrong"])
        }
        for j, (x, s, *_) in enumerate(broken(seed, n, pattern)):
            if j in ids:
                assert ids[j] == sha256(x).hexdigest()
                score(f"{pattern}{seed}-{j}", x, s)
    os.chdir("../published")
    for group in ["validation", "train", "width"]:
        expected = {
            (row["scene"], int(row["sigma"])): row["nearest_sha"]
            for row in csv.DictReader(
                Path("results/quality_" + group + ".csv").read_text().splitlines()
            )
        }
        for names, w, h, s in inputs(group):
            for name in names:
                score(name, get(b, name, w, h), s, expected[name, s])


if __name__ == "__main__":
    checks(*map(Path, sys.argv[1:4]))
