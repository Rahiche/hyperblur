"""Independent two-axis FP64 FFT oracle with direct nonperiodic probes."""

import csv
import sys
from hashlib import sha256

import numpy as np
from scipy.fft import irfft, next_fast_len, rfft

from bench import CORE, Runner, S, configs, items, load


def oracle(x, s, cut=5):
    # Real circular convolution on each independent line with >=r samples of
    # replicated padding on both ends. Crop to positions that cannot wrap.
    y = x.astype(np.float64)
    for axis in (0, 1):
        z = np.moveaxis(y, axis, -1)
        shape = z.shape
        z = z.reshape(-1, z.shape[-1])
        rows, L = z.shape
        r = cut * s
        n = next_fast_len(L + 2 * r)
        k = np.zeros(n)
        i = np.arange(-r, r + 1)
        k[i] = np.exp(-0.5 * (i / s) ** 2)
        k /= k.sum()
        f = rfft(k)
        dest = np.empty_like(z)
        for j in range(0, rows, 256):
            v = np.pad(z[j : j + 256], ((0, 0), (r, r)), mode="edge")
            dest[j : j + 256] = irfft(rfft(v, n=n) * f, n=n)[:, r : r + L]
        y = np.moveaxis(dest.reshape(shape), -1, axis)
    return y


def direct(x, s, rows, cols, cut=5):
    def matrix(t, n):
        k = np.arange(-cut * s, cut * s + 1)
        g = np.exp(-0.5 * (k / s) ** 2)
        g /= g.sum()
        return np.stack(
            [np.bincount((k + i).clip(0, n - 1), g, minlength=n) for i in t]
        )

    a = matrix(rows, x.shape[0])
    b = matrix(cols, x.shape[1])
    return np.stack([(a @ x[:, :, j]) @ b.T for j in range(x.shape[2])], -1)


def metrics(y, ref):
    err = np.abs(y - ref)
    edge = np.concatenate([err[0], err[-1], err[:, 0], err[:, -1]])
    mse = (err * err).mean()
    peak = err.max()
    misses = err > 0.500000001
    rms = np.sqrt(mse)
    return [
        20 * np.log10(255 / max(rms, 1e-14)),
        rms,
        np.sqrt(np.mean(edge**2)),
        peak,
        int(misses.sum()),
        int((edge > 0.500000001).sum()),
        float(np.quantile(err, 0.99, overwrite_input=True)),
    ]


def score(r, group):
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(
        [
            "scene",
            "width",
            "height",
            "sigma",
            "method",
            "digest",
            "psnr",
            "rmse",
            "edge",
            "peak",
            "miss",
            "boundary_miss",
            "p99",
            "rgba_peak",
            "rgba_miss",
            "alpha_peak",
            "oracle_gap",
            "diff_precise",
            "worst_byte_gap",
        ]
    )
    for name, w, h, sigmas in items(group):
        x = load(r.home, name, w, h)
        h, w = x.shape[:2]
        y = x.copy()
        opaque = bool(np.all(x[:, :, 3] == 255))
        for s in sigmas:
            ref = oracle(x[:, :, :3] if opaque else x, s)
            rows = np.unique(np.linspace(0, h - 1, 11, dtype=int))
            cols = np.unique(np.linspace(0, w - 1, 13, dtype=int))
            directref = direct(x[:, :, : ref.shape[2]], s, rows, cols)
            gap = np.max(abs(ref[np.ix_(rows, cols)] - directref))
            assert gap < 1e-9, gap
            for m in (
                ["precise"]
                + [k for k in configs(group) if k != "precise"]
                + (["imagej", "tight"] if group == "kodak" else [])
            ):
                if m in ("imagej", "tight"):
                    raw = np.fromfile(
                        r.home / f"{name}-{s}-{m}.bin", dtype=np.uint8
                    ).reshape((h, w, 4))
                    y[:] = raw[:, :, [2, 1, 0, 3]]
                else:
                    f, args, drop = r.bind(m, s, x, y)
                    y.fill(76)
                    code = f(*args)
                    drop(args[0])
                    if code:
                        raise RuntimeError(code)
                if m == "precise":
                    base = y.copy()
                if m == "stream" and w % 8 == 0:
                    assert np.array_equal(base, y)
                err_alpha = np.abs(
                    y[:, :, 3].astype(float) - (255 if opaque else ref[:, :, 3])
                )
                if opaque:
                    assert err_alpha.max() == 0, m
                a = metrics(y[:, :, :3], ref[:, :, :3])
                ch = max(float(err_alpha.max()), a[3])
                diff = np.abs(y.astype(np.int16) - base)
                z.writerow(
                    [
                        name,
                        w,
                        h,
                        s,
                        m,
                        sha256(y).hexdigest()[:24],
                        *a,
                        ch,
                        a[4] + (err_alpha > 0.500000001).sum(),
                        err_alpha.max(),
                        gap,
                        (diff != 0).sum(),
                        diff.max(),
                    ]
                )
            sys.stdout.flush()


def steps(r):
    w, h = 1344, 1080
    z = csv.writer(sys.stdout, lineterminator="\n")
    z.writerow(["sigma", "shift", "method", "x", "y", "comb_x_peak", "comb_y_peak"])
    for s in S:
        x = np.zeros((h, w, 4), np.uint8)
        y = np.empty_like(x)
        for name in CORE:
            f, args, drop = r.bind(name, s, x, y)
            comb = []
            x.fill(0)
            # Sweep all 32 phases simultaneously in the two dimensions.
            for phase in range(32):
                x.fill(0)
                x[:, phase::32, 0] = 255
                x[phase::32, :, 1] = 255
                code = f(*args)
                if code:
                    raise RuntimeError
                interior = 5 * s
                comb.append(
                    [
                        np.max(abs(y[h // 2, interior:-interior, 0] - 255 / 32)),
                        np.max(abs(y[interior:-interior, w // 2, 1] - 255 / 32))
                        if h > 2 * interior
                        else np.nan,
                    ]
                )

            def width(line):
                v = np.maximum.accumulate(line.astype(float) / 255.0)
                lo, hi = np.interp([0.1, 0.9], v, np.arange(len(v)))
                return (hi - lo) / 2.5631031310892

            for shift in [0, 3, 8, 13, 16, 21, 25, 30]:
                x.fill(0)
                x[:, w // 2 + shift :, 0] = 255
                x[h // 2 + shift :, :, 1] = 255
                x[:, :, 2] = x[:, :, 0]
                x[:, :, 3] = 255
                code = f(*args)
                if code:
                    raise RuntimeError
                z.writerow(
                    [
                        s,
                        shift,
                        name,
                        width(y[h // 4, :, 0]),
                        width(y[:, w // 4, 1]),
                        *np.max(comb, axis=0),
                    ]
                )
            drop(args[0])


if __name__ == "__main__":
    r = Runner(sys.argv[1])
    if sys.argv[2] == "steps":
        steps(r)
    else:
        score(r, sys.argv[2])
