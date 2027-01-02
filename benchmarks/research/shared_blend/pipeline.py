"""Falsification control. Add 8-bit target rounding between passes, and
time the Python setup separately. This is an arithmetic model, not Flutter."""

import csv
import json
import sys
import time

import numpy as np
from scipy.ndimage import convolve1d

from bounds import DEN, FIT, HERE, bank
from challenge import improve, improve_static, refined
from evaluate import masks
from holdout import DATA
from model import C, blur, local


def byte(x):
    return np.rint(np.clip(x, 0, 255))


def setup(m, q, name, rules):
    if name == "reference":
        return m, q
    if name == "walsh32":
        return refined("walsh", rules["walsh"], m, q)
    book = np.arange(256) - C
    if name in ("static40", "joint40"):
        base = improve_static(m, book)
    else:
        base = byte(m + C) - C
    if name in ("joint40", "contrast40"):
        d = improve("corner", q, [book / 4] * 4)
    else:
        d = (byte(4 * q + C) - C) / 4
    assert np.array_equal(base + C, byte(base + C))
    assert np.array_equal(4 * d + C, byte(4 * d + C))
    return base, d


def run(w):
    rules = json.loads((HERE / "refined.json").read_text())
    rs = next(masks((68, 120)))[1][:, :66]
    rs = byte(C * (1 + rs)) / C - 1
    for pair, arr in np.load(DATA).items():
        for ch, src in zip("RGB", arr / (2**23)):
            m, q = src[0], src[1:]
            exact = np.stack([local(m, q, r) for r in rs])
            for name in [
                "reference",
                "nearest40",
                "static40",
                "contrast40",
                "joint40",
                "walsh32",
            ]:
                start = time.perf_counter()
                a, b = setup(m, q, name, rules)
                ms = 1e3 * (time.perf_counter() - start)
                cells = np.stack([local(a, b, r) for r in rs])
                for s, row in zip(FIT[5][0], bank(5)):
                    t = blur(exact, row)
                    g = np.array(row[:0:-1] + row) / DEN
                    out = byte(cells)
                    for axis in (-1, -2):
                        out = byte(convolve1d(out, g, axis=axis, mode="wrap"))
                    for path, grid in [("float", blur(cells, row)), ("byte", out)]:
                        err = (grid - t)[:, 12:-12, 12:-12]
                        step = err[1:] - err[:-1]
                        w.writerow(
                            [
                                pair,
                                ch,
                                name,
                                path,
                                s,
                                ms,
                                np.mean(err**2) ** 0.5,
                                abs(err).max(),
                                np.mean(step**2) ** 0.5,
                                abs(step).max(),
                            ]
                        )


if __name__ == "__main__":
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(
        [
            "pair",
            "channel",
            "method",
            "path",
            "sigma",
            "setup_ms",
            "rms",
            "peak",
            "delta_rms",
            "delta_peak",
        ]
    )
    run(w)
