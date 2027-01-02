"""Transfer stress. Different phases, axis combinations, contrast and distances."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np

from fixtures import fixture, model, prior
from run_guard import Run


def variants(t, seed, amount):
    weak = seed < 0
    rng = np.random.default_rng(abs(seed))
    for s in range(32, 97, 16):
        rows, l, spacing = model(t).model(s, True)
        for n in range(amount):
            phase = rng.integers(0, len(rows), 2)
            axes = tuple(rows[i] for i in phase)
            kind = (1, 3)[n % 2]
            orient = n // 2 % 3
            low = int(rng.integers(100, 126) if weak else rng.integers(0, 100))
            dist = 10 ** rng.uniform(-7, -4.7)
            invert = bool(rng.integers(2))
            yield (
                s,
                kind,
                "variant",
                orient,
                low,
                fixture(
                    s, (l, spacing), axes, kind, low, 255 - low, dist, invert, orient
                ),
            )


def stream(t, b, seed, amount, modes):
    apps = Run(t, b)
    previous = {
        r["sha"]
        for r in csv.DictReader(
            Path("../published/results/witness.csv").read_text().splitlines()
        )
    }
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        [
            "group",
            "sigma",
            "axis",
            "kind",
            "low",
            "x",
            "y",
            "reference",
            "sha",
            "mode",
            "value",
            "wrong",
            "enhanced",
            "first",
            "second",
            "third",
            "direct",
        ]
    )

    def run(s, k, g, orient, low, case):
        x, i, j, r = case
        digest = sha256(x).hexdigest()
        assert (digest in previous) == (g == "prior")
        y = np.empty_like(x)
        for m in modes or ["old", "16", "18", "19", "20", "21", "22", "23", "fft"]:
            st = np.zeros(5, np.int32)
            apps.apply(x, y, s, m, st)
            n = int(y[j, i, 0])
            if m == "fft":
                assert n == round(r)
            w.writerow(
                [
                    g,
                    s,
                    orient,
                    k,
                    low,
                    i,
                    j,
                    r,
                    digest,
                    m,
                    n,
                    int(n != round(r)),
                    st[4],
                    st[3],
                    st[1],
                    st[0],
                    st[2],
                ]
            )
        sys.stdout.flush()

    for s, k, x in prior(t):
        run(s, k, "prior", 0, 5, x)
    for args in variants(t, seed, amount):
        run(*args)


if __name__ == "__main__":
    stream(
        Path(sys.argv[1]),
        Path(sys.argv[2]),
        int(sys.argv[3]),
        int(sys.argv[4]),
        sys.argv[5:],
    )
