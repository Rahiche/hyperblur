"""Interior horizontal motion. Optimize in the linear model then challenge the actual byte implementations."""

import csv
import sys
from pathlib import Path

import numpy as np
from study import render

from algebra import analysis, synthesis
from trial import Methods

MODES = (0, 32, 54, 100, 132, 154, 200, 201)


def build(s, m):
    # Coordinates relative to an interior output of phase zero.
    f = analysis(m)
    g, _ = synthesis(m)
    order = 32 if m >= 200 else (m % 100 or 35)
    va = (33 if m >= 100 else 16) / 12 + {3: 60, 5: 100}[order // 10]
    if m >= 200:
        va = 16 / 12 + 44 if m == 200 else 513 / 12
    vs = 128 / 12 + {5: 0, 2: 256 / 3, 4: 80}[order % 10]
    var = s * s - va - vs
    rad = int(np.ceil(4.25 * np.sqrt(var) / 16))
    offsets = np.arange(-rad, rad + 1) * 16
    w = np.exp(-0.5 * offsets**2 / var)
    w /= w.sum()
    # 2048 pixels includes all nonzero coefficients, even at sigma 96.
    rows = np.zeros((25, 2048))
    for i in range(-1, 24):
        for k, z in g.items():
            if (i - k) % 16:
                continue
            for j, v in f.items():
                idx = 1024 + i - k + j + offsets
                assert idx.min() > 1 and idx.max() < 2046
                rows[i + 1, idx] += float(v * z) * w
    assert np.max(abs(rows.sum(1) - 1)) < 2e-14
    return rows


def worst(rows, block):
    avg = np.array([rows[i : i + block].mean(0) for i in range(17)])
    diff = np.roll(avg[:-1], 1, axis=1) - avg[1:]
    px = np.argmax(abs(diff).sum(1))
    py = np.argmax(abs(avg[1:]).sum(1))
    score = 255 / 2 * abs(diff[px]).sum() * abs(avg[py + 1]).sum()
    # Positive half of the difference. Includes possible tiny signed FIR tails.
    signs = np.outer(avg[py + 1], diff[px]) > 0
    return px, py, score, signs


def run(t, b, m, out, gallery, v):
    lab = Methods(t, b, m, out, v)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow("sigma block adversary phase_x phase_y bound method actual".split())
    for s in [32, 64, 96]:
        for mode in MODES:
            rows = build(s, mode)
            for size in [1, 8]:
                px, py, score, mask = worst(rows, size)
                x = np.full((2048, 2048, 4), 255, np.uint8)
                x[:, :, :3] = mask[:, :, None] * 255
                shifted = np.roll(x, -1, axis=1)
                for label in MODES:

                    def value(x, start):
                        y = render(lab, x, s, str(label))
                        return y[
                            1024 + py : 1024 + py + size, start : start + size, 0
                        ].mean()

                    motion = value(shifted, 1023 + px) - value(x, 1024 + px)
                    wr.writerow([s, size, mode, px, py, score, label, motion])
                sys.stdout.flush()


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:7]))
