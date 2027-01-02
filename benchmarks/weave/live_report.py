"""Read native live and moving-pattern results with just Python."""

import gzip
import json
import math
import statistics as st
import sys
from bisect import bisect_left
from collections import Counter
from pathlib import Path


def load(path):
    if path.is_dir():
        path = path / "data.json"
    raw = path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix == ".gz" else raw)


def metal(data):
    """Match commits to Flutter frame intervals. Never sum overlapping buffers."""
    # Four-element entries belong to the optional Core Animation mirror.
    buffers = sorted(r for r in data["metal"] if len(r) == 3)
    counts = {m: Counter() for m in data["methods"]}
    source_count = 0 if data["resident"] else 4
    rejected = set()
    for r in data["rows"]:
        r.update(gpu=[], ready=[], tail=[])
        intervals = zip(r["buildStart"], r["work"], strict=True)
        for t, w in intervals:
            i = bisect_left(buffers, [t])
            j = bisect_left(buffers, [t + w + 1])
            frame = buffers[i:j]
            counts[r["method"]][len(frame)] += 1
            if not frame or any(z < y or y < x - 2 for x, y, z in frame):
                raise ValueError("Missing GPU data or inconsistent clock")
            first = min(b[1] for b in frame)
            end = max(b[2] for b in frame)
            boundary = (
                first if data["resident"] else max(b[2] for b in frame[:source_count])
            )
            r["gpu"].append(end - first)
            r["ready"].append(end - t)
            r["tail"].append(end - boundary)
    # Build and raster stages for successive frames can overlap. If
    # assignment is ambiguous, discard the whole matched block for everyone.
    if data.get("paired"):
        for r in data["rows"]:
            expected = counts[r["method"]].most_common(1)[0][0]
            for g, t, w in zip(r["groups"], r["buildStart"], r["work"], strict=True):
                n = bisect_left(buffers, [t + w + 1]) - bisect_left(buffers, [t])
                if n != expected:
                    rejected.add(g)
        for r in data["rows"]:
            groups = r["groups"]
            for key, values in r.items():
                if isinstance(values, list):
                    r[key] = [
                        v
                        for g, v in zip(groups, values, strict=True)
                        if g not in rejected
                    ]
            if not r["groups"]:
                raise ValueError("No complete groups")
    return {m: dict(v) for m, v in counts.items()}, rejected


def paired_comparison(data, key):
    costs = {}
    for m in data["methods"]:
        buckets = {}
        for row in data["rows"]:
            if row["method"] == m:
                for g, t in zip(row["groups"], row[key], strict=True):
                    buckets.setdefault(g, []).append(t)
        assert all(len(v) == 4 for v in buckets.values())
        costs[m] = {g: st.median(v) for g, v in buckets.items()}
    assert all(c.keys() == costs[data["methods"][0]].keys() for c in costs.values())
    for m, vals in costs.items():
        if m in ["engine", "minimax", "clear"]:
            continue
        result = []
        for control in ["engine", "minimax", "stable"]:
            if control == m:
                continue
            if control not in costs:
                continue
            deltas = [v - costs[control][g] for g, v in vals.items()]
            wins = sum(x < 0 for x in deltas)
            result.append(
                f"{control} {st.median(deltas) / 1000:+.3f}ms ({wins}/{len(vals)})"
            )
        if result:
            print(key, m, *result)


def report(path):
    data = load(path)
    print(path, data["action"], data["width"], data["sigma"])
    if "metal" in data:
        counts, rejected = metal(data)
        print("Command buffers", counts, "Dropped groups", sorted(rejected))
    if data["action"] == "fine":
        print("Tracking RMS/max step/range by channel")
        print(
            "1. comb x, checks, diagonals   2. Weave x, Minimax x, comb y   3. Weave y, Minimax y, comb y   4. 31px comb, 1px checks, 23px diagonal   5. transposed set 4"
        )
    for m in data["methods"]:
        rows = [r for r in data["rows"] if r["method"] == m]
        if data["action"] == "fine":
            for kind in sorted({x["kind"] for x in rows}):
                tests = [x for x in rows if x["kind"] == kind]
                scale = data.get("substeps", 1)
                assert [r["shift"] for r in tests] == [
                    i / scale for i in range(32 * scale)
                ]
                parts = []
                for k in range(3):
                    sse = sum(x["sse"][k] for x in tests)
                    rms = math.sqrt(sse / sum(x["n"] for x in tests[1:]))
                    peak = max(x["maxStep"][k] for x in tests)
                    lo = min(x["low"][k] for x in tests)
                    hi = max(x["high"][k] for x in tests)
                    parts.append(f"{rms:.3f}/{peak}/{lo}-{hi}")
                if "fixedStep" in tests[0]:
                    parts.append(
                        "stationary max " + str(max(max(x["fixedStep"]) for x in tests))
                    )
                print(f"{m:11s}", kind, *parts)
        if data["action"] == "live":
            stats = []
            for key in ["gpu", "ready", "tail", "raster", "work", "span", "ui"]:
                # The fused Metal pass has no separate post-source stage.
                if key not in rows[0] or (key == "tail" and "pass" in data):
                    continue
                p50 = [st.median(r[key]) / 1000 for r in rows]
                p95 = [
                    sorted(r[key])[math.ceil(len(r[key]) * 0.95) - 1] / 1000
                    for r in rows
                ]
                stats.append(f"{key} {st.median(p50):.3f}/{st.median(p95):.3f}")
            fps = st.median(
                (len(r["vsync"]) - 1) * 1e6 / (r["vsync"][-1] - r["vsync"][0])
                for r in rows
            )
            print(
                f"{m:11s}",
                *stats,
                ("-" if data.get("paired") else f"{fps:.1f} fps"),
                " | ",
                *[f"{st.median(r['raster']) / 1000:.2f}" for r in rows],
            )

    if data.get("paired"):
        for key in (
            ("gpu", "ready", "tail", "raster", "work")
            if "metal" in data
            else ("raster", "work")
        ):
            if key != "tail" or "pass" not in data:
                paired_comparison(data, key)


if __name__ == "__main__":
    for name in sys.argv[1:]:
        report(Path(name))
