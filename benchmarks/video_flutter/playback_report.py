"""Validate mobile profiling and video_player records, and reproduce the charts."""

from pathlib import Path
from itertools import product, pairwise
from statistics import median, mean
import json
import sys

from report import SIZES, REF, p95, timestamps

HERE = Path(__file__).resolve().parent
BASE = HERE.parent / "results/video-playback"
PHONES = ["pixel7", "pixel", "galaxy", "iphone16pro", "iphonese3"]
MODES = ["panel", "compact"]


def verify_display(data, phone):
    w, h, hz = SIZES[phone]
    assert data["display"][:2] == [w, h] and abs(data["display"][2] - hz) < 0.5
    assert data["os"] == ("ios" if phone.startswith("iphone") else "android")
    assert "error" not in data


def summarize(rows):
    assert len(rows) == 4
    return {key: [round(row[key], 5) for row in rows] for key in rows[0]}


def timing(requests, frames, ends, prep):
    assert len(requests) == 112 and min(requests) > 0
    assert len(frames) > 30 and all(len(f) == 5 and min(f) >= 0 for f in frames)
    assert all(a[0] < b[0] and a[1] < b[1] for a, b in pairwise(frames))
    assert all(a < b for a, b in pairwise(ends))
    return {
        "update": median(requests) / 1000,
        "tail": p95(requests) / 1000,
        "prep": median(prep) / 1000,
        "span": median(f[4] for f in frames) / 1000,
        "span95": p95([f[4] for f in frames]) / 1000,
        "raster": median(f[3] for f in frames) / 1000,
        "raster95": p95([f[3] for f in frames]) / 1000,
        "outside95": p95([f[4] - f[3] - f[2] for f in frames]) / 1000,
        "rate": 111e6 / (ends[-1] - ends[0]),
        "gaps": 100 * sum(b - a > 50000 for a, b in pairwise(ends)) / 111,
    }


def trace(run):
    timestamps(run["pts"])
    s, e, steps = run["start"], run["end"], run["steps"]
    assert len(s) == len(e) == len(steps) == 128
    assert all(a <= b for a, b in pairwise([v for z in zip(s, e) for v in z]))
    assert all(len(x) == 10 and min(x) >= 0 for x in steps)
    rows = []
    req = []
    prep = []
    for start, end, x in list(zip(s, e, steps))[16:]:
        setup, codec, signal, latch, draw, swap, wait, ahead, worker, main = x
        assert ahead == int(run["variant"] == "ahead")
        req.append(end - start)
        prep.append(ahead * (codec + signal))
        # Request components partition the interval. With read-ahead the
        # codec runs on the previous worker turn. Any stall waiting for
        # that turn to finish belongs to worker dispatch.
        parts = [
            setup,
            (codec + signal) * (1 - ahead),
            latch,
            draw,
            swap,
            wait,
            worker,
            main,
        ]
        rest = end - start - sum(parts)
        assert rest >= 0
        rows.append([end - start, *parts, rest])
    result = timing(req, run["frames"], e[16:], prep)
    fields = [
        "total",
        "setup",
        "codec",
        "latch",
        "submit",
        "swap",
        "wait",
        "worker",
        "main",
        "other",
    ]
    for k, col in zip(fields, zip(*rows), strict=True):
        result[k] = mean(col) / 1000
    return result


def analyze_trace(data, phone):
    verify_display(data, phone)
    assert len(data["decoders"]) == 1 and data["decoders"][0].startswith(
        ("c2.exynos.", "c2.mtk.")
    )
    assert data["sizes"] == dict(panel=[1920, 1080], compact=[240, 135])
    assert len(data["screens"]) == 10 and data["paired"] == []
    for m, i, s in data["screens"]:
        assert i == 127 and len(s) == 72 and 85 < mean(s) < 96
    assert len(data["live"]) == 40
    result = {}
    for m in MODES:
        result[m] = {}
        for v, c in product(
            ["serial", "ahead"] + (["wait"] if m == "panel" else []), [False, True]
        ):
            runs = [
                r
                for r in data["live"]
                if (r["mode"], r["variant"], r["staged"]) == (m, v, c)
            ]
            assert [r["round"] for r in runs] == list(range(4))
            result[m][v + ("Copy" if c else "")] = summarize([trace(r) for r in runs])
    return {"modes": result, "thermal": sorted({t["thermal"] for t in data["live"]})}


def player(run):
    steps = run["steps"]
    timestamps([x[0] for x in steps])
    assert all(len(x) == 5 and min(x) >= 0 for x in steps)
    assert all(a[2] < b[2] and a[4] <= b[4] for a, b in pairwise(steps))
    rows = steps[16:]
    queued = run["route"].endswith(("Ready", "Ahead"))
    assert all((x[3] > 0) == queued for x in rows)
    assert all(rows[0][4] < f[0] <= rows[-1][4] for f in run["frames"])
    return timing(
        [x[1] for x in rows], run["frames"], [x[2] for x in rows], [x[3] for x in rows]
    )


def analyze_player(data, phone):
    verify_display(data, phone)
    result = {}
    screens = {(r, i): values for r, i, values in data["screens"]}
    routes = ["", "Ready"] + ([] if phone.startswith("iphone") else ["Ahead"])
    assert len(data["live"]) == len(routes) * 8
    assert set(data["lengths"]) == {
        "stock",
        *(m + suffix for m in MODES for suffix in routes),
    }
    assert all(
        min(abs(t - 4233331), abs(t - 4266667)) < 3500 for t in data["lengths"].values()
    )
    assert len(data["screens"]) == len(screens) == 3 * len(data["lengths"])
    assert all(
        len(v) == 72 and 0 <= min(v) <= max(v) <= 255 and sum(v) > 0
        for v in screens.values()
    )
    peak = 0
    for mode in MODES:
        result[mode] = {}
        for suffix in routes:
            route = mode + suffix
            for n, ref in [(0, 0), (64, 3), (31, 1)]:
                cells = screens[route, n]
                diff = mean(
                    abs(a - b)
                    for a, b in zip(cells, REF[int(mode == "panel")][ref], strict=True)
                )
                assert diff < 3, (phone, route, n, diff)
                peak = max(peak, diff)
            runs = [r for r in data["live"] if r["route"] == route]
            assert [r["round"] for r in runs] == list(range(4))
            result[mode][suffix.lower() or "serial"] = summarize(
                [player(r) for r in runs]
            )
    # The upstream player's seeks can land on different sides of a cut.
    # Check fallback for nonblack video independently of filtered probes.
    assert all(("stock", i) in screens for i in [0, 31, 64])
    return {
        "modes": result,
        "thermal": sorted({t["thermal"] for t in data["live"]}),
        "mae": round(peak, 3),
    }


def generate():
    db = {}
    for dev in PHONES:
        sessions = (
            ["player"]
            if dev.startswith("iphone")
            else ["player", "repeat", "trace", "trace-repeat"]
        )
        db[dev] = {}
        for name in sessions:
            f = BASE / f"{dev}-{name}.json"
            is_trace = name.startswith("trace")
            result = (analyze_trace if is_trace else analyze_player)(
                json.loads(f.read_text()), dev
            )
            db[dev][name] = result
            print(
                dev,
                name,
                "panel request medians",
                *(
                    f"{k}={median(v['update']):.3f}"
                    for k, v in result["modes"]["panel"].items()
                ),
            )
    out = HERE.parents[1] / "docs/playback-data.js"
    encoded = "window.hbPlayback = " + json.dumps(db, separators=(",", ":")) + ";\n"
    if "--write" in sys.argv:
        out.write_text(encoded)
    else:
        assert out.read_text() == encoded


if __name__ == "__main__":
    generate()
