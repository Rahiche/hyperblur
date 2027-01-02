"""Summarize raw rows. Optional deterministic replay in memory and a fresh timing."""

import csv
import io
import json
import math
import os
import statistics
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"


def read(name):
    with (RESULTS / (name + ".csv")).open() as stream:
        return list(csv.DictReader(stream))


def rms(rows, key):
    return math.sqrt(statistics.mean(float(row[key]) ** 2 for row in rows))


def peak(rows, key):
    return max(float(r[key]) for r in rows)


def groups(rows, key="method"):
    return {
        m: [r for r in rows if r[key] == m] for m in dict.fromkeys(r[key] for r in rows)
    }


def summary():
    rows = read("bounds")
    assert len(rows) == 21
    subset = [r for r in rows if r["family"] == "fit5p4"]
    assert (
        len(subset) == 5
        and min(float(r["shift_lower_minus_quarter"]) for r in subset) > 0
    )
    w = read("witnesses")
    assert len({(r["method"], r["sigma"], r["oy"], r["ox"]) for r in w}) == 100
    print("Max witness error", peak(w, "abs_gap"))
    for r in subset:
        for name in ["shared", "linear", "cubic", "quarter", "quincunx"]:
            worst = peak(
                [x for x in w if x["sigma"] == r["sigma"] and x["method"] == name],
                "raster",
            )
            assert (
                abs(
                    worst - float(r["reflection_optimum" if name == "shared" else name])
                )
                < 1e-8
            )
    q = read("quality")
    assert len(q) == 1755
    print("Quality, RMS peak temporal_RMS for pictures, patterns. Then targeted peak")
    for name, a in groups(q).items():
        print(name, end=" ")
        for cat in [["photos", "facades", "cards"], ["slant", "within", "checker"]]:
            g = [r for r in a if r["scene"] in cat]
            assert len(g) == 60
            print(
                "{:.6f} {:.6f} {:.6f}".format(
                    rms(g, "rms"), peak(g, "peak"), rms(g, "delta_rms")
                ),
                end="  ",
            )
        print("{:.6f}".format(peak([r for r in a if r["scene"] == "attack"], "peak")))
    for name in ["replication", "challenge"]:
        print(name, "expected iid RMS, sampled random RMS, wipe RMS, wipe temporal RMS")
        for method, allrows in groups(read(name)).items():
            b = [r for r in allrows if r["seed"].isdigit()]
            assert len(b) == 48
            masks = groups(b, "mask")
            print(
                method,
                *[
                    f"{x:.7f}"
                    for x in [
                        rms(b, "iid_exact_rms"),
                        rms(masks["random"], "rms"),
                        rms(masks["wipe"], "rms"),
                        rms(masks["wipe"], "delta_rms"),
                    ]
                ],
            )
    h = groups(read("holdout"))
    print("Rendered pairs, RMS peak temporal_RMS temporal_peak worst_mask worst_jump")
    for method, b in h.items():
        assert (
            len(b) == 30
            and len({(r["pair"], r["channel"], r["sigma"]) for r in b}) == 30
        )
        print(
            method,
            *[
                f"{(rms(b, k) if k.endswith('rms') else peak(b, k)):.6f}"
                for k in list(b[0])[4:]
            ],
        )
    for other in ["walshFixed", "vertexJoint", "corner40"]:
        pairs = list(zip(h["walshJoint"], h[other]))
        assert all(
            (r["pair"], r["channel"], r["sigma"])
            == (s["pair"], s["channel"], s["sigma"])
            for r, s in pairs
        )
        print(
            "walshJoint wins over",
            other,
            *[sum(float(r[k]) < float(s[k]) for r, s in pairs) for k in list(b[0])[4:]],
        )
    print("Pipeline, RMS peak temporal_RMS temporal_peak Python median ms")
    for path, p in groups(read("pipeline"), "path").items():
        for method, b in groups(p).items():
            assert len(b) == 30
            print(
                path,
                method,
                *[
                    f"{(rms(b, k) if k.endswith('rms') else peak(b, k)):.6f}"
                    for k in list(b[0])[-4:]
                ],
                round(statistics.median(float(r["setup_ms"]) for r in b), 4),
            )
    ts = [read(f"timing-{i}") for i in (1, 2, 3)]
    print("Microseconds, launch medians then median of medians")
    for stage in ("projection", "filtered"):
        for method in sorted(groups(ts[0])):
            ms = []
            for times in ts:
                obs = [
                    r for r in times if r["stage"] == stage and r["method"] == method
                ]
                assert {int(r["round"]) for r in obs} == set(range(61)) and len(
                    obs
                ) == 61
                ms.append(statistics.median(float(r["us"]) for r in obs))
            print(stage, method, *[round(x, 4) for x in ms + [statistics.median(ms)]])


def run(script, *args):
    return subprocess.check_output(
        [sys.executable, "-B", "-Werror", str(HERE / (script + ".py")), *args],
        cwd=HERE,
        text=True,
    )


def replay():
    for key in ("VECLIB_MAXIMUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS"):
        os.environ[key] = "1"
    for script, file in [("codec", "rules"), ("challenge", "refined")]:
        assert json.loads(run(script, "--fit")) == json.loads(
            (HERE / (file + ".json")).read_text()
        )
        print("Replayed", file, flush=True)
    for script, file in [
        ("bounds", "bounds"),
        ("witness", "witnesses"),
        ("evaluate", "quality"),
        ("codec", "replication"),
        ("challenge", "challenge"),
        ("holdout", "holdout"),
        ("pipeline", "pipeline"),
    ]:
        expected = read(file)
        actual = list(csv.DictReader(io.StringIO(run(script))))
        assert len(actual) == len(expected)
        for i, (x, y) in enumerate(zip(expected, actual)):
            assert x.keys() == y.keys()
            for k in x:
                if k != "setup_ms" and x[k] != y[k]:
                    assert math.isclose(
                        float(x[k]), float(y[k]), abs_tol=1e-8, rel_tol=1e-8
                    ), (file, i, k, x[k], y[k])
        print("Replayed", file, len(actual), flush=True)
    if "--native" in sys.argv:
        t = list(csv.DictReader(io.StringIO(run("timing"))))
        assert len(t) == 854
        print("Fresh native run passed numerical checks", len(t))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    summary()
    if "--replay" in sys.argv:
        replay()
