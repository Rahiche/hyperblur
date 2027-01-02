"""Follow world pixels as the input moves. Full GPU results, never cached."""

import csv
import sys

import numpy as np
from PIL import Image

from quality import D, device, peak, photo, photos, reference, rms, rounded


def metric(y):
    # 8x8 local means, channels kept separate to expose color-only shimmer.
    h, w, c = y.shape
    return y.reshape(h // 8, 8, w // 8, 8, c).mean((1, 3), dtype=np.float32)


def record(out, name, s, m, k, e, prev):
    de = e - prev.get(m, e)
    prev[m] = e
    z = metric(de)
    out.writerow([name, s, m, k, rms(e), peak(e), rms(de), peak(de), peak(z), rms(z)])


def patterns(out, methods, s, frames):
    w, h = 1152, 960
    y, x = np.mgrid[:h, : w + frames]
    # Exact mask of phase_study.metal and two moving checks.
    F = np.array([0, 11, 14, 5, 7, 12, 9, 2, 13, 6, 3, 8, 10, 1, 4, 15])
    A = np.array([0, 11, 7, 12, 9, 2, 14, 5, 1, 10, 6, 13, 8, 3, 15, 4])
    i, j = (y // 2) % 16, (x // 2) % 16
    q = ((x // 32) % 4) * 4 + (y // 32) % 4
    mask = j == (F[i] ^ A[q])
    rev = np.array([int(f"{n:04b}"[::-1], 2) for n in range(16)])
    alt = (((x // 8) ^ (x // 16) ^ (x // 32) ^ (y // 8) ^ (y // 16) ^ (y // 32)) & 1) == 0

    def rgb(a, b, c):
        p = np.full(x.shape + (4,), 255, np.uint8)
        p[:, :, :3] = np.stack((a, b, c), axis=-1) * 255
        return p

    # Adversarial adaptive mask. A separate mask fills every probe on
    # the diagonal sentinel positions used by the "Probe" experiment.
    a, b = (x // 32 + 1).astype(np.uint32), (y // 32 + 1).astype(np.uint32)
    hsh = (a * 1597334677) ^ (b * 3812015801)
    hsh = (hsh ^ (hsh >> 16)) * 2246822519
    row = y // 8 % 4
    aa = (x // 8 % 4) == (((2 * row + row // 2) ^ (hsh >> 30)) & 3)
    sentinel = ((x % 8 < 2) & (y % 8 < 2)) | (
        (x % 8 >= 4) & (x % 8 < 6) & (y % 8 >= 4) & (y % 8 < 6)
    )
    scenes = {
        "survey": rgb(aa, aa | sentinel, (x % 8 == 3) & ~aa),
        "sentinel": rgb(aa | sentinel, aa | sentinel, aa | sentinel),
        "stagger": rgb(
            ((x % 2) ^ (x // 2 % 2) ^ (y // 2 % 2) ^ (x < 576)) != 0,
            ((y % 2) ^ (x // 2 % 2) ^ (y // 2 % 2) ^ (y < 480)) != 0,
            ((x % 2) ^ (y % 2) ^ (x < 576)) != 0,
        ),
        "fine": rgb((x + y) % 2 == 0, (x // 3 + y // 5) % 2 == 0, (3 * x + 5 * y) % 37 < 7),
        "masks": rgb(mask, j == (rev[i] ^ q), alt),
        "diagonal": rgb((x + y) % 32 < 16, (x - y) % 23 < 11, (x + y) % 21 < 10),
        "checks": rgb(
            (x // 8 + y // 8) % 2 == 0, (x // 11 + y // 11) % 2 == 0, (x // 16 + y // 16) % 2 == 0
        ),
        "rails": rgb((3 * x + y) % 47 < 8, (x + 2 * y) % 63 < 8, (x // 13 + y // 9) % 2 == 0),
    }
    with device(w, h, s, methods) as run:
        for name, p in scenes.items():
            prev = {}
            ref = rounded(reference(p, s))[384:576, 416:736]
            for k in range(frames):
                for m, v in run(p[:, k : w + k]):
                    record(out, name, s, m, k, v[384:576, 416 - k : 736 - k] - ref, prev)
            sys.stdout.flush()


def pan(out, methods, s, frames, names):
    w, h = 3840, 2160
    viewer = D / "viewer"

    def save(directory, method, k, rgb):
        Image.fromarray(rgb.astype(np.uint8)).save(
            directory / f"{method}-{k}.png", compress_level=1
        )

    with device(w, h, s, methods) as run:
        for name in names:
            directory = viewer / name
            directory.mkdir(parents=True, exist_ok=True)
            x = photo(name)
            ref = rounded(reference(x, s))[720:1440, 1280:2560]
            prev = {}
            for k in range(frames):
                frame = np.roll(x, -k, axis=1)
                save(directory, "gaussian", k, ref[104:616, 160 + k : 1120 + k])
                for m, v in run(frame):
                    if m in ("splat32_rt", "splatTwo_rt", "splatQuad_rt", "live_rt", "mps"):
                        save(directory, m, k, v[824:1336, 1440:2400])
                    record(out, name, s, m, k, v[720:1440, 1280 - k : 2560 - k] - ref, prev)
                sys.stdout.flush()


def fractional(out, methods, s, frames):
    # Interpolate linear translations of a repeating high-frequency pattern
    # in byte space. Recompute the Gaussian on each quantized input phase.
    w, h = 1152, 960
    y, x = np.mgrid[:h, : w + frames // 4 + 2]
    p = (
        np.stack(
            [((x + y) % 21 < 10), ((x // 3 + y // 5) % 2 == 0), ((11 * x + 7 * y) % 23 < 3)],
            axis=-1,
        ).astype(np.int16)
        * 255
    )
    refs = []
    for a in range(4):
        q = ((p[:, :-1] * (4 - a) + p[:, 1:] * a + 2) // 4).astype(np.uint8)
        refs.append(rounded(reference(q, s)))
    with device(w, h, s, methods) as run:
        prev = {}
        for k in range(frames):
            i, a = divmod(k, 4)
            b = np.full((h, w, 4), 255, np.uint8)
            b[:, :, :3] = (p[:, i : i + w] * (4 - a) + p[:, i + 1 : i + w + 1] * a + 2) // 4
            for m, v in run(b):
                record(
                    out,
                    "quarter",
                    s,
                    m,
                    k,
                    v[384:576, 416 - i : 736 - i] - refs[a][384:576, 416:736],
                    prev,
                )
            sys.stdout.flush()


def width(out, methods, s, frames):
    w, h = 768, 512
    x = photo("library")[512 : 512 + h, 1536 : 1536 + w].copy()
    prev = {}
    for k in range(frames):
        sigma = s + k
        ref = rounded(reference(x, sigma))
        with device(w, h, sigma, methods) as run:
            for m, v in run(x):
                record(out, "width", sigma, m, k, v - ref, prev)
        sys.stdout.flush()


if __name__ == "__main__":
    task, methods, s, frames = sys.argv[1:5]
    out = csv.writer(sys.stdout, lineterminator="\n")
    out.writerow(
        [
            "scene",
            "sigma",
            "method",
            "frame",
            "rms",
            "peak",
            "delta_rms",
            "delta_peak",
            "block_delta_peak",
            "block_delta_rms",
        ]
    )
    args = out, methods.split(","), int(s), int(frames)
    if task == "patterns":
        patterns(*args)
    elif task == "fractional":
        fractional(*args)
    elif task == "width":
        width(*args)
    elif task == "pan":
        pan(*args, sys.argv[5:] or photos)
    else:
        raise ValueError(task)
