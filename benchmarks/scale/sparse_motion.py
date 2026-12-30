"""Model translation through the 5-level atlas at its endpoint widths.

Native-size crops and synthetic inputs. Linear combinations of 8-bit SDR codes
in double precision, excluding all hardware, pixel pack and readback effects.
"""

import csv
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.ndimage import convolve1d

from banks import bank, DEN

W, H = 1280, 704
X, Y = W // 32, H // 32
MODES = ("spectral", "shuffled", "eight", "reverse", "minimax")
DATA = Path(__file__).resolve().parents[2] / "docs/assets"


def offsets(x, y):
    s = (x * [37, 101, 53, 73] + y * [59, 29, 113, 47] + [5, 17, 83, 131]) % 251
    s = (s * s + [23, 37, 47, 53]) % 251
    return s * s % 251


def locations(mode):
    y, x = np.mgrid[-2 : Y + 2, -2 : X + 2][:, :, :, None]
    if mode in ("spectral", "reverse", "minimax"):
        f, a = (
            (
                [0, 11, 14, 5, 7, 12, 9, 2, 13, 6, 3, 8, 10, 1, 4, 15],
                [0, 11, 7, 12, 9, 2, 14, 5, 1, 10, 6, 13, 8, 3, 15, 4],
            )
            if mode == "spectral"
            else (
                [int(f"{i:04b}"[::-1], 2) for i in range(16)],
                [0, 3, 1, 2, 12, 15, 13, 14, 4, 7, 5, 6, 8, 11, 9, 10],
            )
        )
        if mode == "minimax":
            f = [6, 10, 1, 13, 8, 2, 15, 5, 3, 9, 4, 14, 11, 7, 12, 0]
            a = [0, 15, 6, 9, 3, 12, 5, 10, 13, 2, 11, 4, 14, 1, 8, 7]
        u = np.array(a)[4 * (x % 4) + y % 4] ^ f
        v = np.broadcast_to(np.arange(16), u.shape)
    else:
        assert mode in ("shuffled", "eight")
        k = 1 if mode == "shuffled" else 2
        j, i = np.divmod(np.arange(16 // k), 4)
        u = 4 * i + (k * j + offsets(x, y)[:, :, i]) % 4
        v = 4 * k * j + (k * i + offsets(y + 67, x + 97)[:, :, j]) % (4 * k)
    assert np.all(np.diff(np.sort(v), axis=-1) > 0)
    assert np.all(np.diff(np.sort(u), axis=-1) > 0)
    return 32 * y + 2 * v, 32 * x + 2 * u


def sources(indices):
    for name in ["alpine_golden", "tokyo_neon"]:
        img = np.asarray(Image.open(DATA / (name + ".jpg")).convert("RGB"))
        assert img.shape == (768, 1376, 3)
        yield name, img[32 : 32 + H, 48 : 48 + W]
    y, x = np.mgrid[0:H, 0:W]
    t = np.clip((2 * x + y) / (2 * W + H), 0, 1)
    gradient = np.stack([17 + 182 * t, 26 + 184 * t, 95 + 141 * t], axis=2).astype(
        np.uint8
    )
    yield "gradient", gradient
    img = Image.fromarray(gradient)
    draw = ImageDraw.Draw(img)
    for i in range(12):
        a = 34 + 312 * (i % 4)
        b = 32 + 218 * (i // 4)
        draw.rounded_rectangle(
            (a, b, a + 270, b + 185), 24, ("#062247", "#d8efec", "#ed7048")[i % 3]
        )
        draw.ellipse((a + 14, b + 14, a + 76, b + 76), fill="#fab26c")
        draw.rounded_rectangle((a + 21, b + 135, a + 140, b + 146), 5, "#348bb1")
    yield "cards", np.asarray(img)
    text = Image.new("L", (W, H), 0)
    draw = ImageDraw.Draw(text)
    font = ImageFont.load_default(size=16)
    for i in range(32):
        draw.text(
            (8, 22 * i),
            "HyperBlur  0123456789   |   device preview    " * 5,
            font=font,
            fill=255,
        )
    yield "text", np.asarray(text)[:, :, None]
    for name, mask in [
        ("comb", x % 32 == 0),
        ("diagonal", (3 * x + 5 * y) % 37 < 7),
        ("checks", (x // 3 + y // 5) % 2 == 0),
        ("grid", (x % 8 < 2) | (y % 8 < 2)),
    ]:
        yield name, mask[:, :, None].astype(np.uint8) * 255
    for mode, (cy, cx) in indices.items():
        mask = np.zeros((H, W, 1), np.uint8)
        for dy in range(2):
            for dx in range(2):
                mask[cy[2:-2, 2:-2] + dy, cx[2:-2, 2:-2] + dx] = 255
        yield mode + "_mask", mask


def reduce(img, indices):
    # Use guard values from edge replication before reducing either way.
    full = np.pad(img, ((64, 64), (64, 64), (0, 0)), mode="edge")
    yield "dense", full.reshape(Y + 4, 32, X + 4, 32, -1).mean(axis=(1, 3))
    for mode, (y, x) in indices.items():
        yield (
            mode,
            sum(
                full[64 + y + j, 64 + x + i].mean(axis=2)
                for i in range(2)
                for j in range(2)
            )
            * 0.25,
        )


def sample(field, kernel, shift):
    z = convolve1d(
        convolve1d(field, kernel, 0, mode="nearest"), kernel, 1, mode="nearest"
    )
    # Track a fixed interior lattice of input points moving toward the left.
    y, x = np.mgrid[192 : H - 192 : 8, 224 : W - 192 : 8]
    fx = (x - shift + 0.5) / 32 + 1.5
    fy = (y + 0.5) / 32 + 1.5
    i, j = fx.astype(int), fy.astype(int)
    a, b = (fx - i)[:, :, None], (fy - j)[:, :, None]
    return (1 - b) * ((1 - a) * z[j, i] + a * z[j, i + 1]) + b * (
        (1 - a) * z[j + 1, i] + a * z[j + 1, i + 1]
    )


def main():
    indices = {name: locations(name) for name in MODES}
    rows = bank(5)
    csvout = csv.writer(sys.stdout, lineterminator="\n")
    csvout.writerow(
        [
            "scene",
            "sigma",
            "method",
            "shift",
            "rms",
            "peak",
            "delta_rms",
            "delta_peak",
            "mean",
        ]
    )
    for name, img in sources(indices):
        prev = {}
        for frame in range(32):
            grids = dict(reduce(np.roll(img, -frame, axis=1), indices))
            for sigma, taps in [(48, rows[0]), (104, rows[-1])]:
                kernel = np.array(taps[:0:-1] + taps) / DEN
                ref = sample(grids["dense"], kernel, frame)
                for mode, grid in grids.items():
                    p = sample(grid, kernel, frame)
                    e = p - ref
                    delta = e - prev[sigma, mode] if frame else None
                    prev[sigma, mode] = e

                    def stats(v):
                        if v is None:
                            return ["", ""]
                        return [
                            f"{np.sqrt(np.mean(v * v)):.6f}",
                            f"{np.abs(v).max():.6f}",
                        ]

                    csvout.writerow(
                        [
                            name,
                            sigma,
                            mode,
                            frame,
                            *stats(e),
                            *stats(delta),
                            f"{p.mean():.6f}",
                        ]
                    )


if __name__ == "__main__":
    main()
