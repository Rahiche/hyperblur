import csv
import sys
from pathlib import Path

import numpy as np


def read(file):
    return list(
        csv.DictReader((Path("results") / (file + ".csv")).read_text().splitlines())
    )


def show(data, pan):
    for s in ["64", "32"]:
        print(
            "sigma",
            s,
            "ms50 ms95    rgb_rms peak  motion_rms 95th_peak max_peak   photo_peak rail_peak",
        )
        for method in sorted({a["method"] for a in data}):
            ms = [
                float(a["ms"])
                for a in data
                if a["method"] == method and a["sigma"] == s and int(a["trial"]) >= 0
            ]
            if not ms:
                continue
            g = [
                a
                for a in pan
                if a["method"] == method and a["sigma"] == s and int(a["frame"]) > 0
            ]

            def values(k, which=g):
                return [float(a[k]) for a in which] or [0]

            print(
                f"{method:13}",
                *np.round(
                    [
                        *np.percentile(ms, [50, 95]),
                        np.mean(values("rgb_rmse")),
                        max(values("rgb_peak")),
                        np.mean(values("motion_rms")),
                        *np.percentile(values("motion_peak"), [95, 100]),
                        max(
                            values(
                                "motion_peak",
                                [a for a in g if a["scene"] not in ["rail", "cut"]],
                            )
                        ),
                        max(
                            values(
                                "motion_peak", [a for a in g if a["scene"] == "rail"]
                            )
                        ),
                    ],
                    4,
                ),
            )


if __name__ == "__main__":
    show(read(sys.argv[1]), read(sys.argv[2]) if len(sys.argv) > 2 else [])
