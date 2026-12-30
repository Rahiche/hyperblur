"""Verify decoded frames and raw Android video measurements, with paired timings."""

from collections import defaultdict
import hashlib
from itertools import pairwise
import json
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent
DATA = HERE.parents[2] / "results/focus"
DEVICES = ("galaxy", "a05s", "pixel7", "pixel")
COMMON = "clear copyDense copy16 dense mirror"
STUDIES = {
    "video": COMMON + " lattice minimax",
    "split": COMMON + " minimax split16 split32 splitGrid",
    "stages": COMMON + " halfDense quarterDense split32 split16 copySplit32 splitGrid",
}


STUDIES["replay"] = STUDIES["stages"]


def check(device, study):
    data = json.loads((DATA / f"{device}-{study}.json").read_text())
    assert data["hardware"] and data["decoder"]
    w, h = data["videoWidth"], data["videoHeight"]
    assert (w, h) == (1920, min(1080, data["height"]))
    assert data["width"] >= w
    runs = data["runs"]
    methods = STUDIES[study].split()
    arms = {(k, sync) for k in methods for sync in [True, False]}
    if study in ("stages", "replay"):
        arms.update(("prep/" + k, True) for k in methods if k != "clear")
    assert len(runs) == len(arms) * 3
    for i in range(3):
        assert {
            (r["method"], r["sync"]) for r in runs[i * len(arms) : (i + 1) * len(arms)]
        } == arms
    samples = defaultdict(list)
    for i, r in enumerate(runs):
        assert all(
            len(r[k]) == 112 for k in ("startsUs", "elapsedUs", "latchUs", "ptsUs")
        )
        assert min(r["elapsedUs"]) > 0 and min(r["latchUs"]) > 0
        assert all(a < b for a, b in pairwise(r["startsUs"]))
        assert r["ptsUs"] == [
            100000 + ((i + 1) * 128 + n) * 1000000 // 30 for n in range(16, 128)
        ]
        key = r["method"]
        if r["sync"]:
            samples[key].append(round(median(r["elapsedUs"]) / 1000, 4))
        else:
            samples["rate/" + key].append(
                round(111e6 / (r["startsUs"][-1] - r["startsUs"][0]), 3)
            )
            samples["acquire/" + key].append(round(median(r["latchUs"]) / 1000, 4))
    q = data["quality"]
    assert [r["frame"] for r in q] == [i for i in range(128) if i % 8 in (0, 1, 7)]
    count = 15 * ((w + 31) // 32 + 4) * ((h + 31) // 32 + 4)
    for r in q:
        i = r["frame"]
        if i:
            assert r["change"][1] > 0
        for k in methods:
            if i in (8, 32, 64, 96):
                peak, total, n = r["screen_" + k]
                assert (
                    n == 3 * data["width"] * data["height"]
                    and peak <= total <= n * peak
                )
                if k == "clear":
                    assert peak > 30 and total > n * 0.02
                if k == "copyDense":
                    assert peak == 0
            if k == "clear":
                continue
            peak, total, n, delta, err = r[k]
            assert n == count and 0 <= peak <= 255 and peak <= total <= peak * n
            assert 0 <= delta <= 510 and delta <= err <= delta * n
            if i == 0 or i % 8 == 7:
                assert delta == 0
            if k == "copyDense":
                assert peak == 0
    print(
        device,
        study,
        data["renderer"],
        data["decoder"],
        w,
        h,
        "thermal",
        sorted(set(r["thermal"] for r in runs)),
    )
    print(
        "median preparation ms / scene ms / unpaced fps | atlas MAE / peak / adjacent residual peak / screen peak"
    )
    chart = {}
    for k in methods:
        row = [
            samples["prep/" + k],
            samples[k],
            samples["rate/" + k],
            samples["acquire/" + k],
        ]
        quality = (
            []
            if k == "clear"
            else [
                round(sum(r[k][1] for r in q) / (len(q) * count), 4),
                max(r[k][0] for r in q),
                max(r[k][3] for r in q),
                max(r["screen_" + k][0] for r in q if r["frame"] in (8, 32, 64, 96)),
            ]
        )
        print(
            f"{k:14}",
            *(f"{median(x):6.3f}" if x else "     —" for x in row[:3]),
            "|",
            *quality,
        )
        chart[k] = [row, quality]
    return dict(
        chart=chart, width=w, height=h, thermal=sorted(set(r["thermal"] for r in runs))
    )


def verify():
    assert (
        hashlib.sha256((HERE.parent / "reel.mp4").read_bytes()).hexdigest()
        == "e15fd1f06d8ca2c71c46f88f1d59049a9710133a6437f7d018bff07a1829e593"
    )
    return {
        d: {
            t: check(d, t)
            for t in STUDIES
            if t == "stages"
            or (t == "replay" and d in ("galaxy", "a05s"))
            or (t in ("video", "split") and d != "pixel7")
        }
        for d in DEVICES
    }


if __name__ == "__main__":
    verify()
