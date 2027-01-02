import csv
import statistics as st
from pathlib import Path


def read(file):
    return list(csv.DictReader(Path("results", file + ".csv").read_text().splitlines()))


if __name__ == "__main__":
    for s in ["32", "64"]:
        data = read("pan")
        print(
            s,
            "width avg, max abs shift, avg rmse, peak, avg pooled motion, worst pooled, worst on photos",
        )
        for a in dict.fromkeys(x["method"] for x in data):
            h = [
                x
                for x in data
                if x["sigma"] == s and x["method"] == a and int(x["frame"]) > 0
            ]
            u = [x for x in read("width") if x["sigma"] == s and x["method"] == a]
            if not h:
                continue
            print(
                a,
                *[
                    round(f([abs(float(x[k])) for x in g] or [0]), 4)
                    for f, k, g in [
                        (st.mean, "sigma_est", u),
                        (max, "midpoint", u),
                        (st.mean, "rgb_rmse", h),
                        (max, "rgb_peak", h),
                        (st.mean, "motion_rms", h),
                        (max, "motion_peak", h),
                        (
                            max,
                            "motion_peak",
                            [x for x in h if x["scene"] in ("neon", "library", "duck")],
                        ),
                    ]
                ],
            )
