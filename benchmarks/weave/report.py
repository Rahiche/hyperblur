"""Score native Flutter renders. Requires numpy, scipy and Pillow for quality."""

import gzip
import json
import math
import statistics as stats
import sys
from pathlib import Path


def reference(image, sigma):
    import numpy as np
    from scipy.signal import fftconvolve

    radius = math.ceil(4 * sigma)
    taps = np.exp(-0.5 * (np.arange(-radius, radius + 1) / sigma) ** 2)
    taps /= taps.sum()
    for axis in (0, 1):
        pad = [(0, 0)] * 3
        pad[axis] = (radius, radius)
        image = fftconvolve(
            np.pad(image, pad, mode="edge"),
            taps.reshape((-1, 1, 1) if axis == 0 else (1, -1, 1)),
            mode="valid",
            axes=axis,
        )
    return image


def quality(folder, data):
    import numpy as np
    from PIL import Image

    def read(name):
        return np.asarray(
            Image.open(folder / f"{name}.png").convert("RGB"), dtype=float
        )

    result = {}
    for name in ("edge", "orbit", "tide", "drift", "alpine_golden", "tokyo_neon"):
        gt = reference(read(name), data["sigma"])
        result[name] = {}
        for m in data["methods"]:
            delta = read(f"{name}-{m}") - gt
            rms = np.mean(delta**2) ** 0.5
            result[name][m] = [
                round(float(20 * np.log10(255 / rms)), 2),
                round(float(np.abs(delta).max()), 2),
            ]
    return result


def report(file):
    folder = file if file.is_dir() else file.parent
    raw = (folder / "data.json" if file.is_dir() else file).read_bytes()
    data = json.loads(gzip.decompress(raw) if file.suffix == ".gz" else raw)
    if file.name.endswith("-delta.json"):
        print(file, "RGBA mean absolute and peak error")
        for name, values in data.items():
            print(name, values["mae"], values["peak"])
        return
    mode = data["action"]
    print(file, data["width"], data["sigma"], mode)
    if mode == "quality":
        if file.is_dir():
            data["images"] = quality(folder, data)
            if {"solo", "lanes"}.issubset(data["methods"]):
                import numpy as np
                from PIL import Image

                def pixels(name, method):
                    return np.asarray(
                        Image.open(folder / f"{name}-{method}.png"), dtype=np.int16
                    )

                data["quadMaxDelta"] = {
                    name: int(
                        np.abs(pixels(name, "solo") - pixels(name, "lanes")).max()
                    )
                    for name in data["images"]
                }
            (folder / "scores.json").write_text(
                json.dumps(data, separators=(",", ":")) + "\n"
            )
        print("method width comb checks diag", *data["images"])
    else:
        print("method width median p95 (ms) | rounds")
    for m in data["methods"]:
        rows = [r for r in data["rows"] if r["method"] == m]
        print(m, data["widths"].get(m, 0), end=" ")
        if mode == "quality":
            assert len(rows) == 32
            print(
                max(r["comb"] for r in rows),
                *[
                    round(
                        math.sqrt(
                            sum(r["sse"][i] for r in rows)
                            / sum(r["n"] for r in rows[1:])
                        ),
                        3,
                    )
                    for i in (0, 1)
                ],
                *[
                    "{:.1f}/{:.1f}".format(*tuple(scene[m]))
                    for scene in data["images"].values()
                ],
            )
        else:
            batches = (
                [[r["us"] / (12 if mode == "fields" else 1) for r in rows]]
                if mode in ("export", "fields")
                else [r["raster"] for r in rows]
            )
            p50 = [stats.median(b) / 1000 for b in batches]
            p95 = [sorted(b)[math.ceil(len(b) * 0.95) - 1] / 1000 for b in batches]
            print(
                f"{stats.median(p50):.3f} {stats.median(p95):.3f}",
                "|",
                *(f"{n:.3f}" for n in p50),
            )


if __name__ == "__main__":
    for f in sys.argv[1:]:
        report(Path(f))
