"""Validate the recorded L4 and native, Flutter and web exports without a GPU."""

import json
from itertools import pairwise
from math import isfinite
from pathlib import Path
from statistics import mean, median

DATA = Path(__file__).resolve().parents[1] / "results/ports"
SCENES = ["orbit", "tide", "drift"]
SIZES = (1920, 3840)


def gpu():
    lines = (DATA / "l4.txt").read_text().splitlines()
    assert lines[-1] == "KNOTS_COMPLETE"
    records = [
        line.split()
        for line in lines
        if line.startswith(("samples_ms ", "timing_ms ", "quality "))
    ]
    assert len(records) == 12 * 6
    print("L4 4K  median  p95  PSNR  MAE vs cubic  max")
    for method in ("spectral", "reversal", "dense", "original"):
        for mode in ("cubic", "plain", "fitted"):

            def find(tag, method=method, mode=mode):
                return [a[3:] for a in records if a[:3] == [tag, method, mode]]

            (raw,) = find("samples_ms")
            samples = sorted(map(float, raw))
            assert len(samples) == 100 and all(isfinite(t) and t > 0 for t in samples)
            (timing,) = find("timing_ms")
            t, p95 = map(float, timing)
            assert abs(t - median(samples)) < 1e-6 and p95 == samples[94]
            quality = find("quality")
            assert sorted(r[0] for r in quality) == list("0123")
            assert all(r[1::2] == ["psnr", "cubic_mae", "cubic_max"] for r in quality)
            psnr = mean(float(r[2]) for r in quality)
            mae = mean(float(r[4]) for r in quality)
            peak = max(int(r[6]) for r in quality)
            if mode == "cubic":
                assert mae == 0 and peak == 0
            print(method, mode, t, p95, round(psnr, 3), round(mae, 6), peak)


def check(path, expected, fixtures):
    rows = json.loads(path.read_text())
    keys = {
        (method, w, scene)
        for method in expected
        for w in SIZES
        for scene in SCENES + ["edge"]
    }
    for r in rows:
        m, w, scene = r["method"], r["width"], r["scene"]
        keys.remove((m, w, scene))
        assert len(r["us"]) == 10 and all(isinstance(t, int) and t > 0 for t in r["us"])
        a = r["red"]
        assert all(isinstance(v, int) and 0 <= v <= 255 for v in a)
        assert 8 <= r["radius"] <= 192
        if scene == "edge":
            assert len(a) == 257 and a[0] < 10 and a[-1] > 245
            assert all(y >= x - 2 for x, y in pairwise(a))
            if m not in ("HyperBlur", "Fitted"):
                cal = r["calibration"]
                assert cal[0][0] == 64 and len(cal) <= 4
                assert (
                    abs(min(cal, key=lambda pair: abs(pair[1] - 162))[0] - r["radius"])
                    < 1e-4
                )
        else:
            k = f"{w}-{scene}"
            src = fixtures[k]["values"]
            mask = fixtures[k + "-mask"]["values"]
            assert len(src) == len(mask) == len(a) == 576

            def error(alpha, a=a, src=src, mask=mask):
                return mean(abs(x - y) for x, y, b in zip(a, src, mask) if b == alpha)

            # Catch inverted images, wrong masks and accidental identity renders.
            assert error(0) < 1 and error(255) > 1, (
                path,
                m,
                w,
                scene,
                error(0),
                error(255),
            )
    assert not keys
    for m in expected:
        for w in SIZES:
            by_scene = {
                r["scene"]: r for r in rows if r["method"] == m and r["width"] == w
            }
            edge = by_scene["edge"]
            width = 2 * sum(26 <= v <= 229 for v in edge["red"])
            assert 152 <= width <= 172, (path, m, w, width)
            assert all(row["radius"] == edge["radius"] for row in by_scene.values())
            timings = [median(by_scene[s]["us"]) / 1000 for s in SCENES]
            print(
                path.stem,
                w,
                m,
                width,
                " ".join(f"{t:.3f}" for t in timings),
                f"{median(timings):.3f}",
            )


if __name__ == "__main__":
    gpu()
    fixtures = json.loads((DATA / "fixtures.json").read_text())
    assert len(fixtures) == 16 and all(
        len(r["sha256"]) == 64 for r in fixtures.values()
    )
    print("session width method edge_px orbit_ms tide_ms drift_ms median_ms")
    sessions = {
        "mac-apple": ["SwiftUI", "CoreImage"],
        "mac-chrome": ["Canvas2D"],
        "android-native": ["RenderEffect"],
        "sim-apple": ["SwiftUI", "CoreImage"],
    }
    for system in ["mac", "android"]:
        sessions[system + "-flutter"] = ["Flutter", "HyperBlur"]
        sessions[system + "-fitted"] = ["Flutter", "Fitted"]
    for name, expected in sessions.items():
        check(DATA / (name + ".json"), expected, fixtures)
