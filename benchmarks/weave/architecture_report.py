"""Check the Metal study, including CPU checks for the captured tile means."""

import itertools
import json
import math
import statistics as st
import sys
from pathlib import Path

from live_report import load
from report import quality


def score(folder, data):
    import numpy as np
    from PIL import Image

    names = data["hardware"]["methods"]
    data["methods"] = ["stable", *names]
    images = quality(folder, data)
    widths = {}
    for method in data["methods"]:
        red = np.asarray(Image.open(folder / f"edge-{method}.png"))[:, :, 0]
        row = red[len(red) // 2]
        widths[method] = int(np.sum((row >= 26) & (row <= 229)))
    means = {}
    for scene in images:
        img = np.array(Image.open(folder / f"{scene}.png").convert("RGBA"))
        h, w = img.shape[:2]
        # The native producer wraps the translation and then clamps the
        # viewport, with one extra guard tile on each side.
        moved = np.roll(img, (-3, -17), axis=(0, 1))
        padded = np.pad(
            moved, ((32, 32 + (-h) % 32), (32, 32 + (-w) % 32), (0, 0)), mode="edge"
        )
        expect = (
            padded.reshape(padded.shape[0] // 32, 32, padded.shape[1] // 32, 32, 4).sum(
                axis=(1, 3), dtype=np.uint32
            )
            / 1024
        )
        means[scene] = {}
        for m in names:
            tiles = np.fromfile(folder / f"{scene}-{m}.f16", dtype="<f2").reshape(
                expect.shape
            )
            error = np.abs(tiles.astype(float) * 255 - expect)
            assert np.isfinite(error).all()
            means[scene][m] = float(error.max())
    data.update(images=images, meanErrors=means, edgeWidths=widths)
    (folder / "scores.json").write_text(json.dumps(data, separators=(",", ":")) + "\n")


def trials(data, full=None):
    """Return rounds of per-pose timings, keeping every method paired."""
    if data["action"] == "tiles":
        methods = data["hardware"]["methods"]
        rows = [r for r in data["rows"] if r["full"] == full]
        assert [r["round"] for r in rows] == list(range(len(rows)))
        for r in rows:
            assert len(r["order"]) == len(r["times"]) == r["warmup"] + data["samples"]
            assert all(sorted(o) == sorted(methods) for o in r["order"])
            assert all(sorted(t) == sorted(methods) for t in r["times"])
            yield r["times"][r["warmup"] :]
    else:
        methods = data["methods"]
        rows = data["rows"]
        count = len(methods)
        n = data["samples"] * count
        assert len(rows) % n == 0
        assert all(a["tick"] < b["tick"] for a, b in itertools.pairwise(rows))
        for i in range(0, len(rows), n):
            samples = []
            for j in range(i, i + n, count):
                group = rows[j : j + count]
                assert sorted(v["method"] for v in group) == sorted(methods)
                assert all(
                    v["round"] == i // n and v["pose"] == ((j - i) // count + 12) * 7
                    for v in group
                )
                samples.append({v["method"]: v[full] for v in group})
            yield samples


def timing(runs):
    data = runs[0]
    live = data["action"] == "present"
    for d in runs:
        assert all(
            d[k] == data[k]
            for k in (
                "action",
                "width",
                "height",
                "sigma",
                "scene",
                "methods",
                "samples",
            )
        )
        assert all(
            d["hardware"][k] == data["hardware"][k]
            for k in ("device", "methods", "simd", "tileSize")
        )
    methods = data["methods"] if live else data["hardware"]["methods"]
    if live:
        frames = [d["hardware"]["frames"] for d in runs]
        print("Submitted / fetched", *frames)
    metrics = (
        {"gpu": "GPU to Flutter texture", "call": "Dart call"}
        if live
        else {False: "GPU to grid", True: "GPU expanded to full size"}
    )
    for metric, label in metrics.items():
        print(label, "median / p95 in µs | session medians")
        batches = [list(trials(d, metric)) for d in runs]
        for m in methods:
            medians = []
            p95 = []
            wins = total = 0
            for rounds in batches:
                mid, tail = [], []
                for samples in rounds:
                    times = [v[m] for v in samples]
                    assert all(math.isfinite(t) and t > 0 for t in times)
                    mid.append(st.median(times))
                    tail.append(sorted(times)[math.ceil(0.95 * len(times)) - 1])
                    wins += sum(v[m] < v["pyramid"] for v in samples)
                    total += len(times)
                medians.append(st.median(mid))
                p95.append(st.median(tail))
            print(
                f"{m:13s} {st.median(medians):8.2f} / {st.median(p95):8.2f}",
                f"{wins}/{total} faster than pyramid" if m != "pyramid" else "",
                "|",
                *(round(v, 1) for v in medians),
            )


def report(path):
    d = load(path)
    print(path, d["hardware"]["device"], d["width"], d["action"])
    if d["action"] in ("tiles", "present"):
        timing([d])
    elif d["action"] == "tileQuality":
        if path.is_dir():
            score(path, d)
        for m in d["methods"]:
            psnr = min(v[m][0] for v in d["images"].values())
            peak = max(v[m][1] for v in d["images"].values())
            tile = max((v[m] for v in d["meanErrors"].values() if m in v), default=None)
            print(m, "min PSNR", psnr, "peak", peak, "max tile error", tile)
    elif d["action"] == "tileMotion":
        assert [r["kind"] for r in d["rows"]] == [1, 2, 3, 4]
        for m in d["hardware"]["methods"]:
            tests = [a for r in d["rows"] for a in r["motion"] if a["method"] == m]
            assert len(tests) == 4 and all(
                t["n"] > 0 and len(t["steps"]) == 32 for t in tests
            )
            print(m, "max steps", *[max(max(v) for v in t["steps"]) for t in tests])
    else:
        raise ValueError("Expected an Apple tile study")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--combine"]:
        timing([load(Path(name)) for name in sys.argv[2:]])
    else:
        for name in sys.argv[1:]:
            report(Path(name))
