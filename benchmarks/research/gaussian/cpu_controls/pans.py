"""Apply all contenders to the full frames of the three original blind pans."""

import csv
import sys
from pathlib import Path

import numpy as np
from photos import read
from study import fixture, luma, render, smooth

from trial import Methods
from witness import MODES


def run(t, b, m, out, gallery, v):
    app = Methods(t, b, m, out, v)
    app.n = 4
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow("scene method frame rgb_rmse rgb_peak motion_rms motion_peak".split())
    for name in ["library", "rail", "london"]:
        world = (
            read(gallery, name) if name == "london" else fixture(name, t, 3840, 2160)
        )
        ref = render(app, world, 64, "fft")[720:1440, 1280:2624, :3]
        prev = {}
        # Grid phase has period 16. Retain all 64 positions as in the player.
        for k in range(64):
            x = np.roll(world, -k, axis=1)
            for mode in MODES:
                arr = render(app, x, 64, str(mode))[720:1440, 1280:2560, :3]
                err = arr.astype(np.int16) - ref[:, k : k + 1280]
                field = smooth(luma(err[:, 72 - k : 1272 - k]))
                dt = field - prev.get(mode, field)
                prev[mode] = field
                wr.writerow(
                    [
                        name,
                        mode,
                        k,
                        np.sqrt(np.mean(np.square(err, dtype=np.float32), dtype=float)),
                        abs(err).max(),
                        np.sqrt(np.mean(dt**2)),
                        abs(dt).max(),
                    ]
                )
            sys.stdout.flush()


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:7]))
