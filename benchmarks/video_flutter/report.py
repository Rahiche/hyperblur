"""Validate paired renderer, clocked Flutter playback and visible-frame probes."""

from pathlib import Path
from statistics import median
from itertools import product, pairwise
import json, math, sys, hashlib

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "results/video-flutter"
REF = json.loads((HERE / "reference.json").read_text())
SIZES = {
    "pixel": (2142, 960, 120),
    "pixel7": (2264, 1080, 90),
    "a05s": (2400, 1080, 90),
    "galaxy": (2343, 1080, 90),
    "iphone16pro": (2622, 1206, 120),
    "iphonese3": (1334, 750, 60),
}
MODES = ["full", "compact", "panel"]
PROBES = [0, 31, 32, 64, 96]
SESSIONS = {"b": "dense", "d": "repeat", "a": "single", "c": "stratified"}


def ms(n):
    return round(n / 1000, 5)


def p95(values):
    return sorted(values)[math.ceil(0.95 * len(values)) - 1]


def timestamps(seq):
    assert len(seq) == 128 and all(abs(t - i * 1e6 / 30) < 5 for i, t in enumerate(seq))


def analyze(d, device):
    ios = device.startswith("iphone")
    w, h, hz = SIZES[device]
    assert set(d) == {"os", "display", "decoders", "sizes", "screens", "paired", "live"}
    assert d["os"] == ("ios" if ios else "android")
    assert d["display"][:2] == [w, h] and abs(d["display"][2] - hz) < 0.5
    assert d["sizes"] == dict(compact=[240, 135], panel=[1920, 1080], full=[1920, 1080])
    assert len(d["decoders"]) == 1
    name = d["decoders"][0]
    assert (
        name == "VideoToolbox AVC hardware"
        if ios
        else name.startswith(("c2.qti.", "c2.exynos.", "c2.mtk.", "OMX.qcom."))
    )
    assert [(r[0], r[1]) for r in d["screens"]] == list(product(MODES, PROBES))
    result = {}
    for m in MODES:
        out = result[m] = {
            "native": [],
            "first": [],
            "second": [],
            "directFirstCount": [],
            "update": [],
            "update95": [],
            "span": [],
            "raster": [],
            "rate": [],
            "costly": [],
        }
        screens = [r[2] for r in d["screens"] if r[0] == m]
        assert all(len(x) == 72 and min(x) >= 0 and max(x) < 256 for x in screens)
        expected = REF[int(m == "panel")]
        err = sum(abs(x - y) for u, v in zip(screens, expected) for x, y in zip(u, v))
        out["screen"] = round(err / 360, 3)
        assert out["screen"] < 3, (m, out["screen"])
        assert all(
            sum(abs(a - b) for a, b in zip(screens[i], screens[i + 1])) > 700
            for i in [1, 2, 3]
        )
    assert [(r["mode"], r["round"]) for r in d["paired"]] == list(
        product(MODES, range(3))
    )
    for run in d["paired"]:
        m = run["mode"]
        out = result[m]
        rows = run["rows"]
        timestamps([x[0] for x in rows])
        for i, row in enumerate(rows):
            assert len(row) == (6 if run["round"] == 0 and i in PROBES else 5)
            assert type(row[4]) is bool and all(
                v > 0 and math.isfinite(v) for v in row[1:4]
            )
        if run["round"] == 0:
            n = math.prod(d["sizes"][m]) * 3
            checks = [rows[i][5] for i in PROBES]
            for peak, total, large, light in checks:
                assert 0 <= peak <= 255 and 0 <= large <= n and 0 < light < n * 255
                assert (
                    max(peak, large * 5)
                    <= total
                    <= large * peak + (n - large) * min(peak, 4)
                )
                assert total < 2 * n
            out["quality"] = [
                max(x[0] for x in checks),
                round(sum(x[1] for x in checks) / (5 * n), 5),
                round(100 * sum(x[2] for x in checks) / (5 * n), 5),
            ]
        timed = [row for i, row in enumerate(rows) if i >= 16 and i not in PROBES]
        assert len(timed) == 108 and 20 < sum(x[4] for x in timed) < 88
        out["native"].append([ms(median(x[k] for x in timed)) for k in (2, 3)])
        # row[4] means RGB ran first. Compare the same position across
        # randomly assigned, disjoint frames to check for order effects.
        out["directFirstCount"].append(sum(not x[4] for x in timed))
        for pos, label in enumerate(("first", "second")):
            out[label].append(
                [
                    ms(median(x[2 + path] for x in timed if x[4] == (path != pos)))
                    for path in (0, 1)
                ]
            )
        out.setdefault("wins", []).append(sum(x[2] < x[3] for x in timed))
    assert len(d["live"]) == 12
    for i in range(3):
        trials = d["live"][i * 4 : i * 4 + 4]
        assert {(t["mode"], t["staged"], t["round"]) for t in trials} == set(
            product(["panel", "compact"], [True, False], [i])
        )
        for run in trials:
            timestamps(run["pts"])
            start, end = run["start"], run["end"]
            assert len(start) == len(end) == 128
            assert all(
                a <= b
                for a, b in pairwise([t for pair in zip(start, end) for t in pair])
            )
            duration = [e - s for s, e in zip(start[16:], end[16:])]
            frames = run["frames"]
            assert len(frames) > 20 and all(len(f) == 5 and min(f) >= 0 for f in frames)
            assert all(a[0] < b[0] and a[1] < b[1] for a, b in pairwise(frames))
            out = result[run["mode"]]
            for metric, stat in [
                ("update", ms(median(duration))),
                ("update95", ms(p95(duration))),
                ("span", ms(median(f[4] for f in frames))),
                ("raster", ms(median(f[3] for f in frames))),
                ("rate", round(111e6 / (end[-1] - end[16]), 3)),
                ("costly", round(100 * sum(t > 1e6 / 30 for t in duration) / 112, 3)),
            ]:
                if len(out[metric]) <= i:
                    out[metric].append([None, None])
                out[metric][i][int(run["staged"])] = stat
    heat = sorted(set(r["thermal"] for r in d["paired"] + d["live"]))
    return dict(decoder=name, thermal=heat, modes=result)


def summary(r):
    return [median(xs) for xs in zip(*r)]


def main(write):
    assert (
        hashlib.sha256((HERE.parent / "ports/gles/reel.mp4").read_bytes()).hexdigest()
        == "e15fd1f06d8ca2c71c46f88f1d59049a9710133a6437f7d018bff07a1829e593"
    )
    db = {}
    for phone in SIZES:
        db[phone] = {}
        for letter, study in SESSIONS.items():
            if phone.startswith("iphone") and letter in ("a", "c"):
                continue
            data = json.loads((DATA / f"{phone}-{study}.json").read_text())
            report = db[phone][study] = analyze(data, phone)
            for m, out in report["modes"].items():
                direct, copy = summary(out["native"])
                print(
                    phone,
                    study,
                    m,
                    round(direct, 3),
                    round(copy, 3),
                    f"{100 * (1 - direct / copy):.1f}%",
                    summary(out["update"]),
                    summary(out["span"]),
                )
    target = HERE.parents[1] / "docs/decoder-data.js"
    generated = "window.hbDecoder = " + json.dumps(db, separators=(",", ":")) + ";\n"
    if write:
        target.write_text(generated)
    else:
        assert target.read_text() == generated


if __name__ == "__main__":
    main("--write" in sys.argv)
