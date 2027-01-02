"""Extend the parent's exact-arithmetic construction to the wider fits."""

import csv
import math
import sys
from pathlib import Path

import numpy as np

from fallback import dispatch
from protocol import All


def run(home):
    # Use a scratch copy of the parent model with the new support radius.
    import model7

    apps = All(home)
    z = csv.writer(sys.stdout, lineterminator="\n")
    methods = (
        "rim",
        "tier3",
        "quick",
        "strip",
        "wide",
        "dot",
        "lsStrip",
        "fallback",
        "dct9",
        "dct10",
        "fftd11",
    )
    z.writerow(
        [
            "sigma",
            "phase",
            "radius",
            "target",
            "initial",
            "coarse",
            "ideal_L1",
            "strategy",
            "row",
            "col",
            "value",
            "sha",
            "reran_fft",
        ]
    )
    from hashlib import sha256

    for s in (32, 48, 64, 80, 96):
        rows, lim, d = model7.model(s, True)
        phase, base, g, coarse, _ = max(rows, key=lambda t: abs(t[1] - t[2]).sum())
        for kind, k in (("initial", base), ("coarse", coarse)):
            delta = np.outer(k, k) - np.outer(g, g)
            a = np.where(delta > 0.0, 250.0, 5.0)
            value = g @ a @ g
            coeff = np.outer(g, g)
            remain = np.floor(value) + 0.5 - 0.000010 - value
            # Use large coefficients first. Sorting the entire square is unnecessary.
            for i in np.argsort(-coeff.ravel()):
                if abs(remain) < 1e-10 or coeff.flat[i] < 1e-13:
                    break
                t = np.clip(
                    np.round(remain / coeff.flat[i]), -a.flat[i], 255 - a.flat[i]
                )
                remain -= t * coeff.flat[i]
                a.flat[i] += t
            stride = math.lcm(d, s // 4)
            shift = ((lim + phase) // stride + 1) * stride
            at = shift + phase
            n = ((shift + lim + 16) // 16) * 16
            x = np.full((n, n, 4), 115, np.uint8)
            x[shift - lim : shift + lim + 1, shift - lim : shift + lim + 1, 0] = a
            x[:, :, 3] = 255
            ref = g @ a @ g
            for m in methods:
                y = np.empty_like(x)
                redo = 0
                if m == "fallback":
                    redo = int(dispatch(apps, s, x, y))
                else:
                    apps.run(m, s, x, y)
                if m == "fftd11":
                    assert y[at, at, 0] == round(ref)
                z.writerow(
                    [
                        s,
                        phase,
                        kind,
                        ref,
                        base @ a @ base,
                        coarse @ a @ coarse,
                        float(abs(k - g).sum()),
                        m,
                        at,
                        at,
                        y[at, at, 0],
                        sha256(x).hexdigest(),
                        redo,
                    ]
                )


if __name__ == "__main__":
    run(Path(sys.argv[1]))
