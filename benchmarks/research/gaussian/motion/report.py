import json
from pathlib import Path
from statistics import median

import numpy as np

from inspect_data import read

reviews = read("viewer")
assert (
    len(reviews) == 10 and len({(a["scene"], a["comparison"]) for a in reviews}) == 10
)
print("Personal comparison with the Gaussian")
for v in reviews:
    print(v["scene"], v["comparison"], v["decision"])
print(
    "Timed whole calls. Pooled median, p95, maximum in ms and per-photo paired ratio libass native / method"
)
digests = {}
for seed in [907331, 713471]:
    data = read(f"frames_{seed}")
    assert len(data) == 672
    for row in data:
        key = tuple(row[k] for k in ["scene", "width", "trial", "method"])
        assert digests.setdefault(key, row["digest"]) == row["digest"]
    for w in ["1920", "3840"]:
        print(seed, w)

        def sample(label):
            return [
                a
                for a in data
                if a["method"] == label and a["width"] == w and int(a["trial"]) >= 0
            ]

        def medians(label):
            points = sample(label)
            assert len(points) == 48
            return np.array(
                [
                    median(float(a["ms"]) for a in points if a["scene"] == k)
                    for k in ["kingfisher", "london", "road", "station"]
                ]
            )

        for label in ["default", "a_4_8", "tier3", "ass0", "ass384", "a_8_16"]:
            arr = np.array([float(a["ms"]) for a in sample(label)])
            print(
                label,
                *np.round(
                    [
                        *np.percentile(arr, [50, 95, 100]),
                        median(medians("ass0") / medians(label)),
                    ],
                    3,
                ),
            )
print(
    "Step widths across 32 phases. Mean, minimum, maximum and largest center shift in pixels"
)
data = read("step_full")
for s in [32, 64]:
    for a in ["default", "a_4_8", "tier3", "ass0", "ass384"]:
        g = [v for v in data if v["method"] == a and int(v["sigma"]) == s]
        assert len(g) == 32
        widths = [float(v["sigma_est"]) for v in g]
        print(
            s,
            a,
            *np.round(
                [
                    np.mean(widths),
                    min(widths),
                    max(widths),
                    max(abs(float(v["midpoint"])) for v in g),
                ],
                3,
            ),
        )
print("Loop, method, mean VMAF, mean SSIM, peak temporal error and max RGB error")
for f in sorted(Path("results").glob("*.json")):
    raw = json.loads(f.read_text())
    scene, label = f.stem.split("_", 1)
    data = [r for r in read("loops") if r["scene"] == scene and r["method"] == label]
    assert len(raw["frames"]) == len(data) == 96
    scores = raw["pooled_metrics"]
    print(
        scene,
        label,
        round(scores["vmaf"]["mean"], 2),
        round(scores["float_ssim"]["mean"], 6),
        round(max(float(r["temporal_peak"]) for r in data), 3),
        max(float(r["peak"]) for r in data),
    )
