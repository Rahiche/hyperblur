"""Measure apparent width and pointwise temporal errors during a pixel-locked pan."""

import csv
import sys
from pathlib import Path

import numpy as np
from run_guard import photo

from engine import Engine


def fixture(name, t, w, h):
    if name in ("library", "neon", "duck", "kyoto", "skyline", "peaks"):
        im = photo(t, name)
        i = (3840 - w) // 2
        j = (2160 - h) // 2
        return im[j : j + h, i : i + w].copy()
    y, x = np.ogrid[:h, :w]
    out = np.full((h, w, 4), 255, np.uint8)
    if name == "cut":
        out[:, :, :3] = np.where((x + 0.09 * y) % 460 < 230, 239, 16)[:, :, None]
    if name == "rail":
        # Hard texture with changing contrast and large blocks of sky.
        stripe = x % 8 < 3
        out[:, :, :3] = np.where(
            (x + 0.19 * y) % 640 < 315,
            np.where(stripe, 255, 15),
            np.where(y % 12 < 4, 242, 190),
        )[:, :, None]
        out[h // 2 - 3 : h // 2 + 3, :, :3] = [249, 85, 0]
    if name == "step":
        out[:, : w // 2, :3] = 0
    return out


def render(engine, x, s, a):
    y = np.empty_like(x)
    if a == "skip":
        # Deliberately aliased control, one pixel per 8x8 block.
        sparse = x[4::8, 4::8].repeat(8, 0).repeat(8, 1)
        assert sparse.shape == x.shape
        engine.apply(sparse, y, s, "default")
    else:
        engine.apply(x, y, s, a)
    return y


def smooth(v):
    # Pool signed residual over an 8x8 angular neighborhood in screen pixels.
    h, w = v.shape
    return v.reshape(h // 8, 8, w // 8, 8).mean((1, 3))


def luma(x):
    return x[:, :, 0] * 0.2126 + x[:, :, 1] * 0.7152 + x[:, :, 2] * 0.0722


def compare(engine, t, s, methods, report):
    w, h = 1152, 896
    margin = 5 * s + 32
    for name in ("neon", "library", "duck", "cut", "rail"):
        world = fixture(name, t, w + 64, h)
        base = render(engine, world, s, "fft")
        for a in methods:
            prev = None
            for k in range(33):
                x = world[:, k : k + w].copy()
                y = render(engine, x, s, a)
                u = slice(margin, h - margin)
                v = slice(margin + 32 - k, w - margin - k)
                ref = base[u, margin + 32 : w - margin, :3]
                out = y[u, v, :3]
                err = out.astype(np.int16) - ref
                z = smooth(luma(err))
                rms = np.sqrt(np.mean(err.astype(float) ** 2))
                change = np.zeros_like(z) if prev is None else z - prev
                report.writerow(
                    [
                        name,
                        s,
                        a,
                        k,
                        rms,
                        np.abs(err).max(),
                        np.mean(abs(z)),
                        np.max(abs(z)),
                        np.sqrt(np.mean(change**2)),
                        np.max(abs(change)),
                    ]
                )
                prev = z
            sys.stdout.flush()


def steps(engine, t, s, methods, report):
    w, h = 1280, 832
    for k in range(32):
        x = fixture("step", t, w, h)
        x[:, w // 2 : w // 2 + k, :3] = 0
        for a in methods:
            y = render(engine, x, s, a)
            v = y[h // 2 - 8 : h // 2 + 8, :, 1].mean(axis=0)
            mid = w // 2 + k

            def at(t):
                j = np.argmax(v >= 255 * t)
                return j - 1 + (255 * t - v[j - 1]) / (v[j] - v[j - 1])

            report.writerow(
                [s, a, k, (at(0.9) - at(0.1)) / 2.563103, at(0.5) - mid + 0.5]
            )


if __name__ == "__main__":
    t, b, m = map(Path, sys.argv[1:4])
    app = Engine(t, b, m)
    fn = sys.argv[4]
    writer = csv.writer(sys.stdout, lineterminator="\n")
    if fn == "steps":
        writer.writerow("sigma method phase sigma_est midpoint".split())
        for s in (32, 64):
            steps(app, t, s, sys.argv[5:], writer)
    else:
        writer.writerow(
            "scene sigma method frame rgb_rmse rgb_peak mean_bias peak_bias motion_rms motion_peak".split()
        )
        for s in (32, 64):
            compare(app, t, s, sys.argv[5:], writer)
