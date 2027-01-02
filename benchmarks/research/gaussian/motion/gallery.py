"""Render blind loops as lossless still sequences for seekable local playback."""

import csv
import sys
from hashlib import sha256
from pathlib import Path

import numpy as np
from PIL import Image

from study import Engine, fixture, luma, render, smooth

W, H = 896, 480
N = 96


def save(root, scene, name, k, v):
    path = root / "assets" / scene / name
    path.mkdir(parents=True, exist_ok=True)
    Image.fromarray(v[:, :, :3]).save(path / f"{k}.png", compress_level=1)


def cases(scene, t, engine, root, wr, which):
    ramp = scene == "sweep"
    s = 32
    pad = 192 if not ramp else 0
    w, h = W + 2 * pad, H + 2 * pad
    base = fixture(
        "neon" if scene in ("neon", "sweep") else scene, t, w + (0 if ramp else N), h
    )
    save(
        root,
        scene,
        "source",
        0,
        base[pad : pad + H, pad : pad + W + (0 if ramp else N)],
    )
    if not ramp:
        ref = render(engine, base, s, "fft")
    methods = ["default", "a_4_8", "ass0" if not ramp else "ass384", "skip"] + (
        [] if ramp else ["tier3"]
    )
    last = {}
    for k in range(N):
        if ramp:
            s = 24 + 0.5 * k
            x = base
            # The vDSP oracle accepts integer sigma only. Half-step kernels
            # are generated independently with the same clamped convention.
            from scipy.fft import irfft, next_fast_len, rfft

            z = base[:, :, :3].astype(np.float64)
            for dim in (0, 1):
                j = np.moveaxis(z, dim, -1)
                L = j.shape[-1]
                rad = int(np.ceil(5 * s))
                size = next_fast_len(L + 2 * rad)
                f = np.zeros(size)
                q = np.arange(-rad, rad + 1)
                f[q] = np.exp(-0.5 * (q / s) ** 2)
                f /= f.sum()
                v = np.pad(j, ((0, 0), (0, 0), (rad, rad)), mode="edge")
                z = np.moveaxis(
                    irfft(rfft(v, n=size) * rfft(f), n=size)[..., rad : rad + L],
                    -1,
                    dim,
                )
            gold = np.floor(z + 0.5).clip(0, 255).astype(np.uint8)
        else:
            x = base[:, k : k + w].copy()
            gold = ref[pad : pad + H, pad + k : pad + k + W, :3]
        if not which:
            save(root, scene, "gauss", k, gold)
        for label in which or methods:
            y = render(engine, x, s, label)[pad : pad + H, pad : pad + W, :3]
            save(root, scene, label, k, y)
            err = y.astype(np.int16) - gold
            e = luma(err)
            change = (
                (e - last[label] if ramp else e[:, 7:-1] - last[label][:, 8:])
                if k
                else np.zeros_like(e)
            )
            d = smooth(change)
            last[label] = e
            wr.writerow(
                [
                    scene,
                    k,
                    s,
                    label,
                    np.sqrt(np.mean(err.astype(float) ** 2)),
                    np.max(abs(err)),
                    np.mean(np.abs(d)),
                    np.max(np.abs(d)),
                    sha256(y.tobytes()).hexdigest(),
                ]
            )
        if k % 16 == 0:
            sys.stdout.flush()


if __name__ == "__main__":
    t, b, m, root = map(Path, sys.argv[1:5])
    root.mkdir(exist_ok=True, parents=True)
    engine = Engine(t, b, m)
    wr = csv.writer(sys.stdout, lineterminator="\n")
    wr.writerow(
        "scene frame sigma method rmse peak temporal_mean temporal_peak sha".split()
    )
    for scene in ["neon", "rail", "library", "sweep"]:
        cases(scene, t, engine, root, wr, sys.argv[5:])
