"""All candidate frames are independently rendered in full 4K. Store a lossless 1:1 window and the entire first frame."""

import csv
import sys
from pathlib import Path

import numpy as np
from photos import read
from PIL import Image
from study import fixture, luma, render, smooth

from speed import Lab

N = 64


def save(file, a):
    file.parent.mkdir(exist_ok=True, parents=True)
    Image.fromarray(np.ascontiguousarray(a[:, :, :3])).save(file, compress_level=1)


def clips(t, b, m, out, gallery, dest, *variants):
    lab = Lab(t, b, m, out)
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(
        "scene method frame crop_rms crop_peak motion_rms motion_peak full_rms full_peak".split()
    )
    for scene in ("library", "rail", "london"):
        img = (
            read(gallery, scene) if scene == "london" else fixture(scene, t, 3840, 2160)
        )
        base = render(lab, img, 64, "fft")
        folder = dest / "assets" / scene
        r = slice(720, 1440)
        save(folder / "source/0.png", img[r, 1280 : 2560 + N])
        save(folder / "source/full.png", img)
        save(folder / "gauss/0.png", base[r, 1280 : 2560 + N])
        save(folder / "gauss/full.png", base)
        prev = {}
        for k in range(N):
            x = np.roll(img, -k, axis=1)
            ref = base[r, 1280 + k : 2560 + k, :3]
            if k in [7, 63]:
                chk = render(lab, x, 64, "fft")[r, 1280:2560, :3]
                assert np.array_equal(ref, chk), np.count_nonzero(ref != chk)
            for mode in variants or ("c_4_16_-8", "c_2_16_-8", "a_4_8", "default"):
                y = render(lab, x, 64, mode)
                assert y[:, :, 3].min() == 255
                view = y[r, 1280:2560, :3]
                save(folder / mode / (str(k) + ".png"), view)
                full = ["", ""]
                if k == 0:
                    save(folder / mode / "full.png", y)
                    diff = y[:, :, :3].astype(np.int16) - base[:, :, :3]
                    full = [
                        np.sqrt(
                            np.mean(np.square(diff, dtype=np.float32), dtype=float)
                        ),
                        np.abs(diff).max(),
                    ]
                err = view.astype(np.int16) - ref
                # Follow the identical 1200x720 scene rectangle over the pan.
                field = smooth(luma(err[:, 72 - k : 1272 - k]))
                change = field - prev.get(mode, field)
                prev[mode] = field
                writer.writerow(
                    [
                        scene,
                        mode,
                        k,
                        np.sqrt(np.mean(np.square(err, dtype=np.float32), dtype=float)),
                        np.abs(err).max(),
                        np.sqrt(np.mean(change**2)),
                        np.max(abs(change)),
                        *full,
                    ]
                )
            sys.stdout.flush()


if __name__ == "__main__":
    clips(*map(Path, sys.argv[1:7]), *sys.argv[7:])
