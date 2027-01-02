"""Additional checks run after measuring, including the offline comparison."""

import shutil
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter1d

from quality import D, device, photo, reference, rounded

methods = ["splat32_rt", "splatTwo_rt", "splatQuad_rt", "mps", "live_rt"]
out = D / "viewer"


def validate():
    rng = np.random.default_rng(881)
    x = rng.integers(0, 256, (153, 317, 4), np.uint8)
    x[:, :, 3] = 255
    for s in (32, 48, 64, 96):
        exact = x[:, :, :3].astype(np.float64)
        for axis in (0, 1):
            exact = gaussian_filter1d(exact, s, axis=axis, mode="nearest", truncate=5)
        assert np.array_equal(reference(x, s), exact.astype(np.float32))
    print("FFT agrees at float32 precision with direct spatial filtering at four sigmas.")
    with device(317, 153, 64, methods) as run:
        original = dict(run(x))
        for val in (0, 1, 63, 127, 128, 193, 254, 255):
            y = np.full_like(x, val)
            y[:, :, 3] = 255
            for m, z in run(y):
                assert np.all(z == val), (m, val, z.min(), z.max())
        for m, z in run(x):
            assert np.array_equal(z, original[m])
    print(
        "Eight constant fields, opaque alpha and a repeat after overwriting unrelated outputs passed on 317 x 153."
    )


def inspect():
    count = 0
    with device(3840, 2160, 64, methods) as run:
        for name in ("library", "neon", "skyline"):
            src = photo(name)
            r = rounded(reference(src, 64))
            for k in range(33):
                expected = r[824:1336, 1440 + k : 2400 + k]
                assert np.array_equal(
                    expected, np.asarray(Image.open(out / name / f"gaussian-{k}.png"))
                )
                for m, v in run(np.roll(src, -k, axis=1)):
                    assert np.array_equal(
                        v[824:1336, 1440:2400], np.asarray(Image.open(out / name / f"{m}-{k}.png"))
                    )
                count += 1 + len(methods)
    print("PNG crops checked against new device runs and fresh reference calculations", count)


def bars():
    # A 32px, 50%-duty phase reversal. Keep it at fixed brightness to reveal
    # spurious moving bands. Render full 4K and capture the center crop.
    w, h = 3840, 2160
    q = np.arange(w + 33) - w // 2
    p = (((q % 32 < 16) ^ (q < 0)) * 255).astype(np.uint8)
    line = np.rint(gaussian_filter1d(p.astype(float), 64, mode="nearest", truncate=5))
    folder = out / "stripes"
    folder.mkdir(exist_ok=True, parents=True)
    prev = {}
    worst = {m: [0, 0] for m in methods}
    with device(w, h, 64, methods) as run:
        x = np.full((h, w, 4), 255, np.uint8)
        for k in range(33):
            x[:, :, :3] = p[k : k + w][None, :, None]
            ref = np.broadcast_to(line[1440 + k : 2400 + k][None, :, None], (512, 960, 3))
            Image.fromarray(ref.astype(np.uint8)).save(folder / f"gaussian-{k}.png")
            for m, v in run(x):
                Image.fromarray(v[824:1336, 1440:2400]).save(folder / f"{m}-{k}.png")
                err = v[1080, 1440 - k : 2400 - k, 0] - line[1440:2400]
                worst[m][0] = max(worst[m][0], np.max(np.abs(err)))
                worst[m][1] = max(worst[m][1], np.max(np.abs(err - prev.get(m, err))))
                prev[m] = err
    print("4K 32px stripe reversal, 33 frames, tracked row: peak error and peak error change")
    for m, (a, b) in worst.items():
        print(m, int(a), int(b))
    shutil.copyfile(Path("index.html"), out / "index.html")


if __name__ == "__main__":
    validate()
    bars()
    inspect()
