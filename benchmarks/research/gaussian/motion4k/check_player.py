"""Prove the chosen CPU schedule preserves the pixels seen in the blind viewer."""

import sys
from pathlib import Path

import numpy as np
from photos import read
from PIL import Image
from study import fixture, render

from speed import Lab


def player(t, b, m, out, gallery, dest, fast, smooth):
    lab = Lab(t, b, m, out)
    clips = 0
    full = 0
    for scene in ["library", "london", "rail"]:
        src = (
            read(gallery, scene) if scene == "london" else fixture(scene, t, 3840, 2160)
        )
        folder = dest / "assets" / scene
        for k in range(64):
            x = np.roll(src, -k, axis=1)
            for label, old in [(fast, "c_4_16_-8"), (smooth, "t_4_16_-8")]:
                y = render(lab, x, 64, label)
                assert y[:, :, 3].min() == 255
                if k == 0:
                    assert np.array_equal(
                        y[:, :, :3], np.asarray(Image.open(folder / old / "full.png"))
                    )
                    full += 1
                assert np.array_equal(
                    y[720:1440, 1280:2560, :3],
                    np.asarray(Image.open(folder / old / (str(k) + ".png"))),
                )
                clips += 1
    print(f"{fast}, {smooth}: verified {clips} lossless crops and {full} full frames")


if __name__ == "__main__":
    player(*map(Path, sys.argv[1:7]), *sys.argv[7:])
