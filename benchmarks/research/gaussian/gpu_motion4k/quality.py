"""Operate on the full Metal result. Independent, separable 5-sigma reference."""

import csv
import os
import subprocess
import sys
from contextlib import contextmanager
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import fft
from scipy.ndimage import gaussian_filter1d

D = Path(os.environ["D"])
A = Path(os.environ.get("A", "/tmp/hb64da-speed/authors"))
photos = ["library", "neon", "skyline", "duck", "peaks", "kyoto"]


def photo(name, w=3840, h=2160):
    x = np.fromfile(A / (name + ".rgba"), np.uint8).reshape(2160, 3840, 4)
    if (w, h) != (3840, 2160):
        x = np.array(Image.fromarray(x).resize((w, h), Image.Resampling.LANCZOS))
    return x


def prepare():
    for w, h in [(1920, 1080), (1280, 720), (1919, 1079)]:
        sub = D / str(w)
        sub.mkdir(exist_ok=True)
        for name in photos:
            photo(name, w, h).tofile(sub / (name + ".rgba"))


def reference(x, sigma):
    # Pad before BOTH passes, no circular wrap inside the kept region.
    r = int(np.ceil(5 * sigma))
    j = np.arange(-r, r + 1)
    k = np.exp(-0.5 * (j / sigma) ** 2)
    k /= k.sum()
    y = np.empty(x.shape[:2] + (3,), np.float32)
    for c in range(3):
        z = x[:, :, c].astype(float)
        for axis in [1, 0]:
            t = np.moveaxis(z, axis, -1)
            n = t.shape[-1]
            length = fft.next_fast_len(n + 2 * r, real=True)
            g = np.zeros(length)
            g[j] = k
            u = np.pad(t, ((0, 0), (r, r)), mode="edge")
            v = fft.irfft(fft.rfft(u, n=length) * fft.rfft(g), n=length)
            z = np.moveaxis(v[:, r : r + n], -1, axis)
        y[:, :, c] = z
    return y


def rounded(x):
    return np.floor(x + 0.5).clip(0, 255).astype(np.int16)


@contextmanager
def device(w, h, s, methods):
    args = [str(D / "run"), "pipe", str(w), str(h), str(s), ",".join(methods)]
    with subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as pr:

        def run(x):
            assert x.shape == (h, w, 4) and x.dtype == np.uint8
            pr.stdin.write(memoryview(np.ascontiguousarray(x)))
            pr.stdin.flush()
            for m in methods:
                raw = pr.stdout.read(x.nbytes)
                z = np.frombuffer(raw, np.uint8).reshape(x.shape)
                assert z[:, :, 3].min() == 255, (m, z[:, :, 3].min())
                yield m, z[:, :, :3]

        yield run
        pr.stdin.close()
        assert pr.wait() == 0


def rms(x):
    return np.sqrt(np.mean(np.square(x, dtype=np.float32), dtype=float))


def peak(x):
    return np.abs(x).max()


def stills(out, methods, s, w, h, names):
    out.writerow(
        [
            "w",
            "h",
            "sigma",
            "scene",
            "method",
            "float_rms",
            "psnr",
            "err_rms",
            "peak",
            "border_rms",
            "border_peak",
            "inner_rms",
            "inner_peak",
            "bias",
        ]
    )
    with device(w, h, s, methods) as run:
        for name in names:
            x = photo(name, w, h)
            ref = reference(x, s)
            rd = rounded(ref)
            for m, y in run(x):
                e = y - rd
                f = rms(y - ref)
                border = np.hstack(
                    [i.flatten() for i in (e[:s], e[-s:], e[s:-s, :s], e[s:-s, -s:])]
                )
                inner = e[4 * s : -4 * s, 4 * s : -4 * s]
                out.writerow(
                    [
                        w,
                        h,
                        s,
                        name,
                        m,
                        f,
                        20 * np.log10(255 / f),
                        rms(e),
                        peak(e),
                        rms(border),
                        peak(border),
                        rms(inner),
                        peak(inner),
                        np.mean(y - ref, dtype=float),
                    ]
                )
            sys.stdout.flush()


def edges(out, methods, s):
    out.writerow(
        [
            "sigma",
            "method",
            "phase",
            "strength10_90",
            "center_shift",
            "step_peak",
            "line_peak",
            "edge_peak",
        ]
    )
    w, h = 2048, 128
    x = np.full((h, w, 4), 255, np.uint8)
    with device(w, h, s, methods) as run:
        for k in range(32):
            t = w // 2 + k
            x[:, :t, 0] = 0
            x[:, t:, 0] = 255
            x[:, :, 1] = 0
            x[:, t, 1] = 255
            x[:, :, 2] = 0
            x[:, [0, -1], 2] = 255
            ref = gaussian_filter1d(
                x[0, :, :3].astype(float), s, axis=0, mode="nearest", truncate=5.0
            )
            for m, y in run(x):
                v = y[h // 2, :, 0]
                err = np.abs(y - rounded(ref))
                z = np.flatnonzero(v >= 128)
                out.writerow(
                    [s, m, k, ((v > 25) & (v < 230)).sum(), z[0] - t, *np.max(err, axis=(0, 1))]
                )


def stripes(out, methods, s, steps=33):
    # Match CPU reversal/beat tests. Pack three cases in RGB and add a
    # strong (50% duty) grating with an abrupt polarity change.
    out.writerow(
        [
            "sigma",
            "axis",
            "d",
            "kind",
            "method",
            "frame",
            "rms",
            "peak",
            "delta_rms",
            "delta_peak",
            "block_delta_peak",
        ]
    )
    w, h = 2048, 96
    for flip in (0, 1):
        with device(*((h, w) if flip else (w, h)), s, methods) as run:
            for d in (2, 4, 8, 16, 32, 64):
                q = np.arange(w + steps) - 1040
                pattern = (
                    np.stack(
                        [
                            255 * ((q % d == 0) ^ (q < 0)),
                            128 + 127 * np.sin(q * (2 * np.pi / d + 1 / s)),
                            255 * ((q % d < d / 2) ^ (q < 0)),
                        ],
                        axis=-1,
                    )
                    .round()
                    .astype(np.uint8)
                )
                ref = gaussian_filter1d(
                    pattern.astype(float), s, axis=0, mode="nearest", truncate=5.0
                )
                prev = {}
                for k in range(steps):
                    x = np.full((h, w, 4), 255, np.uint8)
                    x[:, :, :3] = pattern[k : k + w]
                    if flip:
                        x = x.transpose(1, 0, 2).copy()
                    for m, y in run(x):
                        if flip:
                            y = y.transpose(1, 0, 2)
                        e = y[:, 640 - k : 1440 - k] - rounded(ref[640:1440])
                        de = e - prev.get(m, e)
                        prev[m] = e
                        for i, kind in enumerate(("reversal", "beats", "square")):
                            v = de[:, :, i]
                            out.writerow(
                                [
                                    s,
                                    "yx"[1 - flip],
                                    d,
                                    kind,
                                    m,
                                    k,
                                    rms(e[:, :, i]),
                                    peak(e[:, :, i]),
                                    rms(v),
                                    peak(v),
                                    peak(v.reshape(h, 100, 8).mean(axis=2)),
                                ]
                            )
                sys.stdout.flush()


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        prepare()
    else:
        task, methods, s = sys.argv[1:4]
        out = csv.writer(sys.stdout, lineterminator="\n")
        opts = out, methods.split(","), int(s)
        if task == "stills":
            stills(*opts, *map(int, sys.argv[4:6]), sys.argv[6:] or photos)
        elif task == "stripes":
            stripes(*opts, *map(int, sys.argv[4:]))
        elif task == "edges":
            edges(*opts)
        else:
            raise ValueError(task)
