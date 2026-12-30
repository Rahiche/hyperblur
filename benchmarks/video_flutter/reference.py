"""Rebuild the independent 6x4 block reference. Requires NumPy and FFmpeg.
Use native plane sizes and limited-range BT.709. This low-frequency check
is intended to catch missing, stale or upside-down frames in Flutter.
"""

import numpy as np, subprocess as sp, json
from pathlib import Path

D = Path(__file__).parent
b = sp.check_output(
    [
        "ffmpeg",
        "-loglevel",
        "error",
        "-i",
        D.parent / "ports/gles/reel.mp4",
        "-vf",
        r"select=eq(n\,0)+eq(n\,31)+eq(n\,32)+eq(n\,64)+eq(n\,96)",
        "-fps_mode",
        "passthrough",
        "-pix_fmt",
        "yuv420p",
        "-f",
        "rawvideo",
        "-",
    ]
)
frames = np.frombuffer(b, np.uint8).reshape(5, 1080 * 1920 * 3 // 2)
y = frames[:, : 1080 * 1920].reshape(5, 1080, 1920)
u, v = np.split(frames[:, 1080 * 1920 :], 2, axis=1)


def subsample(z, n):
    return z.reshape(5, 135, n, 240, n).mean(axis=(2, 4))


y = (subsample(y, 8) - 16) * 255 / 219
u = (subsample(u, 4) - 128) * 255 / 224
v = (subsample(v, 4) - 128) * 255 / 224
ref = np.stack(
    [y + 1.5748 * v, y - 0.187324 * u - 0.468124 * v, y + 1.8556 * u], axis=-1
).clip(0, 255)
src = ref
kernel = np.exp(-0.5 * (np.arange(-18, 19) / 6) ** 2)
kernel /= kernel.sum()
blur = src.copy()
for axis in [1, 2]:
    pad = [(0, 0)] * 4
    pad[axis] = (18, 18)
    blur = np.apply_along_axis(
        lambda x: np.convolve(x, kernel, "valid"), axis, np.pad(blur, pad, mode="edge")
    )


def summaries(p):
    # Compare against the same 160x90 Flutter probe coordinates.
    u = (np.arange(160) + 0.5) * 1.5 - 0.5
    v = (np.arange(90) + 0.5) * 1.5 - 0.5

    def sample(a, axis, coord):
        l = np.floor(coord).astype(int)
        s = [1, 1, 1, 1]
        s[axis] = -1
        return np.take(a, l, axis) * (1 - (coord % 1)).reshape(s) + np.take(
            a, l + 1, axis
        ) * (coord % 1).reshape(s)

    a = sample(sample(p, 2, u), 1, v)
    return (
        np.array(
            [
                a[
                    :,
                    90 * i // 4 : 90 * (i + 1) // 4,
                    160 * j // 6 : 160 * (j + 1) // 6,
                ].mean(axis=(1, 2))
                for i in range(4)
                for j in range(6)
            ]
        )
        .transpose(1, 0, 2)
        .reshape(5, 4, 6, 3)
    )


y, x = np.mgrid[:135, :240]
dx, dy = (
    np.abs((x + 0.5) * 8 - 0.4 * 1920) - 0.32 * 1920 + 68,
    np.abs((y + 0.5) * 8 - 0.38 * 1080) - 0.24 * 1080 + 68,
)
mask = np.hypot(np.maximum(0, dx), np.maximum(0, dy)) <= 68
full = summaries(blur)
panel = summaries(np.where(mask[None, :, :, None], blur, src))

(D / "reference.json").write_text(
    json.dumps([np.rint(z).astype(int).reshape(5, 72).tolist() for z in (full, panel)])
    + "\n"
)
