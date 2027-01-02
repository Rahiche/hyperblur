"""Recompute the tables and check output equivalence from the retained logs."""

import numpy as np

from summary import read

serial = ["final_58421", "final_104729"]
parallel = ["workers_159177", "workers_175129"]
last = ["last_84267", "last_50137"]
one = ["one_41773", "one_161633"]


def check(names, count, n=10):
    cache = {}
    for name in names:
        rows = read(name)
        assert len(rows) == 6 * 2 * (n + 2) * count
        keys = set()
        for r in rows:
            key = (r["scene"], r["width"], r["trial"], r["method"])
            assert key not in keys and float(r["ms"]) > 0
            keys.add(key)
            assert cache.setdefault(key, r["digest"]) == r["digest"]
        assert keys == set(cache)
    return cache


def timing(names):
    for w in ["3840", "1920"]:
        tables = [
            [r for r in read(name) if int(r["trial"]) >= 0 and r["width"] == w]
            for name in names
        ]
        print(w, *names, "each ms p50 p95 max")
        for m in sorted({a["method"] for a in tables[0]}):
            vals = []
            for rows in tables:
                sel = [a for a in rows if a["method"] == m]
                assert len(sel) == (36 if names == one else 60)
                vals.extend(np.percentile([float(a["ms"]) for a in sel], [50, 95, 100]))
            print(f"{m:17}", *[f"{v:.3f}" for v in vals])
        if w == "3840" and names != one:
            cand = "p4_c_4_16_-8" if names != serial else "c_4_16_-8"
            if names == last:
                cand = "p4_r_4_16_-8"
            refs = ["p4_ass0", "p4_a_4_8"] if names != serial else ["ass0", "a_4_8"]
            for ref in refs:
                ratios = []
                for rows in tables:
                    for s in sorted({r["scene"] for r in rows}):

                        def median(mode):
                            return np.median(
                                [
                                    float(a["ms"])
                                    for a in rows
                                    if a["scene"] == s and a["method"] == mode
                                ]
                            )

                        ratios.append(median(ref) / median(cand))
                print(
                    "per photo ratio",
                    ref,
                    "/",
                    cand,
                    "min/median/max",
                    *np.round(np.percentile(ratios, [0, 50, 100]), 3),
                )


def maxima(rows, keys, group="sigma", avg=()):
    print(group, "method", *["mean_" + k for k in avg], *["max_" + k for k in keys])
    for v, m in sorted({(a[group] if group else "", a["method"]) for a in rows}):
        g = [a for a in rows if (not group or a[group] == v) and a["method"] == m]

        def values(k):
            return [float(r[k]) for r in g if r[k] != ""]

        print(
            f"{v:10} {m:13}",
            *[f"{np.mean(values(k)):.5f}" for k in avg],
            *[f"{max(values(k)):.5f}" for k in keys],
        )


if __name__ == "__main__":
    a = check(serial, 11)
    b = check(parallel, 8)
    for (s, w, t, m), digest in b.items():
        assert a[s, w, t, m[3:]] == digest
    print(
        "exact repeat checks", len(a), len(b), "cross wrapper and worker checks", len(b)
    )
    rs = check(last, 8)
    for (scene, w, t, m), digest in rs.items():
        mode = (
            m[3:]
            .replace("q_", "c_")
            .replace("r_", "c_")
            .replace("v_", "t_")
            .replace("s_", "t_")
        )
        assert a[scene, w, t, mode] == digest
    print("fused output checks", len(rs))
    one_call = check(one, 6, 6)
    for (scene, w, t, m), digest in one_call.items():
        mode = m.replace("p1_", "").replace("r_", "c_").replace("s_", "t_")
        assert a[scene, w, t, mode] == digest
    print("single output checks", len(one_call))
    for names in (serial, parallel, last, one):
        timing(names)
    for name in ["clips", "patterns", "photos", "steps"]:
        rows = read(name) + read("tent_" + name)
        if name == "patterns":
            rows += read("ass_patterns")
        print(name)
        if name == "photos":
            maxima(
                rows,
                ["full_rms", "full_peak", "inner_rms", "inner_peak"],
                avg=["full_rms"],
            )
        elif name == "clips":
            maxima(rows, ["full_rms", "full_peak", "motion_peak"], group="scene")
        elif name == "patterns":
            maxima(rows, ["rgb_peak", "motion_peak"])
        else:
            for r in rows:
                r["abs_error"] = abs(float(r["sigma"]) - float(r["sigma_est"]))
                r["abs_mid"] = abs(float(r["midpoint"]))
            maxima(rows, ["abs_error", "abs_mid"])
    print("changing sigma")
    maxima(read("width"), ["rgb_peak", "motion_peak"], group=None, avg=["motion_rms"])
    print("moving full 4K and varying sigma, ms p50 p95 max over_8.33 over_16.67")

    def digests(f):
        return {(r["scene"], r["method"], r["frame"]): r["digest"] for r in read(f)}

    assert digests("continuous") == digests("second_sweep")
    for run in ["continuous", "second_sweep"]:
        for mode in ["p4_r_4_16_-8", "p4_s_4_16_-8"]:
            frames = [
                r for r in read(run) if r["method"] == mode and int(r["frame"]) >= 0
            ]
            assert len(frames) == 240
            ms = np.array([float(r["ms"]) for r in frames])
            print(
                run,
                mode,
                *np.round(np.percentile(ms, [50, 95, 100]), 3),
                sum(ms > 1000 / 120),
                sum(ms > 1000 / 60),
            )
    source = digests("continuous")
    rows = [r for r in read("tails") if int(r["trial"]) >= 0]
    assert len(rows) == 480
    for r in rows:
        if r["method"] != "p4_a_8_8":
            assert r["digest"] == source[r["scene"], r["method"], r["frame"]]
    print("targeted repeat wall-ms p50 p95 max process-ms at max")
    for scene, k in [
        ("stream", "91"),
        ("station", "16"),
        ("station", "17"),
        ("stream", "48"),
    ]:
        for mode in ["p4_r_4_16_-8", "p4_s_4_16_-8", "p4_a_8_8"]:
            sel = [
                r
                for r in rows
                if r["method"] == mode and r["scene"] == scene and r["frame"] == k
            ]
            assert len(sel) == 40
            ms = [float(a["wall_ms"]) for a in sel]
            print(
                scene,
                k,
                mode,
                *np.round(np.percentile(ms, [50, 95, 100]), 3),
                round(float(sel[int(np.argmax(ms))]["cpu_ms"]), 3),
            )
