"""Blind spots of a fixed source grid. Stationary world panned in 1-pixel increments."""

import csv
import sys
from pathlib import Path

import numpy as np
from photos import read
from scipy.ndimage import gaussian_filter1d
from study import luma, render, smooth

from compare4k import scenes
from speed import Lab


def measures(y, ref):
    e = y[:, :, :3].astype(np.int16) - ref[:, :, :3]
    return [
        np.sqrt(np.mean(np.square(e, dtype=np.float32), dtype=float)),
        np.abs(e).max(),
    ]


def test(t, b, m, out, gallery, task, methods):
    lab = Lab(t, b, m, out)
    log = csv.writer(sys.stdout, lineterminator="\n")
    if task == "photos":
        log.writerow(
            "scene sigma method full_rms full_peak inner_rms inner_peak".split()
        )
        for name in scenes:
            im = read(gallery, name)
            for s in [32, 64, 96]:
                ref = render(lab, im, s, "fft")
                u = slice(5 * s, -5 * s)
                for mode in methods:
                    y = render(lab, im, s, mode)
                    assert np.min(y[:, :, 3]) == 255
                    log.writerow(
                        [
                            name,
                            s,
                            mode,
                            *measures(y, ref),
                            *measures(y[u, u], ref[u, u]),
                        ]
                    )
                sys.stdout.flush()
        return
    log.writerow(
        "scene sigma method frame rgb_rmse rgb_peak motion_rms motion_peak".split()
    )
    if task == "width":
        for name in ["station", "stream"]:
            x = read(gallery, name)[500:1012, 1416:2184].copy()
            prev = {}
            for k in range(41):
                s = 24 + k
                from scipy.fft import irfft, next_fast_len, rfft

                z = x[:, :, :3].astype(np.float64)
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
                ref = np.floor(z + 0.5).clip(0, 255).astype(np.uint8)
                for mode in methods:
                    y = render(lab, x, s, mode)
                    field = smooth(luma(y[:, :, :3].astype(np.int16) - ref[:, :, :3]))
                    diff = field - prev.get(mode, field)
                    prev[mode] = field
                    log.writerow(
                        [
                            name,
                            s,
                            mode,
                            k,
                            *measures(y, ref),
                            np.sqrt(np.mean(diff**2)),
                            np.max(abs(diff)),
                        ]
                    )
                sys.stdout.flush()
        return
    assert task == "patterns"
    # 1-D gratings repeated over the entire other dimension. The phase
    # reversal puts grid-aligned first-order errors of like sign at center.
    for s in [32, 64, 96]:
        for d in [2, 4, 8, 16]:
            z = np.arange(2080) - 1040
            for kind in ["reversal", "beats"]:
                if kind == "reversal":
                    v = ((z % d == 0) ^ (z < 0)).astype(np.uint8) * 255
                else:
                    v = (
                        (128 + 127 * np.sin(z * (2 * np.pi / d + 1 / s)))
                        .round()
                        .astype(np.uint8)
                    )
                ref = gaussian_filter1d(
                    v.astype(float), s, mode="nearest", truncate=5.0
                ).round()
                for flip in [0, 1]:
                    name = f"{kind}_{d}_{'y' if flip else 'x'}"
                    prev = {}
                    for k in range(17):
                        p = v[k : k + 2048]
                        x = np.broadcast_to(p[None, :, None], (128, 2048, 4)).copy()
                        x[:, :, 3] = 255
                        if flip:
                            x = x.transpose(1, 0, 2).copy()
                        for mode in methods:
                            y = render(lab, x, s, mode)
                            col = (y[:, 64, 1] if flip else y[64, :, 1])[
                                640 - k : 1440 - k
                            ]
                            err = col.astype(float) - ref[640:1440]
                            field = err.reshape(-1, 8).mean(1)
                            diff = field - prev.get(mode, field)
                            prev[mode] = field
                            log.writerow(
                                [
                                    name,
                                    s,
                                    mode,
                                    k,
                                    np.sqrt(np.mean(err**2)),
                                    np.max(abs(err)),
                                    np.sqrt(np.mean(diff**2)),
                                    np.max(abs(diff)),
                                ]
                            )
                    sys.stdout.flush()


if __name__ == "__main__":
    test(*map(Path, sys.argv[1:6]), sys.argv[6], sys.argv[7:])
