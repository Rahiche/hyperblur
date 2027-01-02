"""Join Flutter frames, GPU completion and Flutter's Core Animation handoff."""

import math
import statistics as st
import sys
from bisect import bisect_left
from collections import defaultdict
from pathlib import Path

from live_report import load, metal

METHODS = ["chip", "stable", "minimax", "engine"]


ROUTES = {"chip": 17, "write": 18, "layer": 19, "tent": 20, "tent8": 21}


def match(data):
    assert (
        data["action"] == "live"
        and data["paired"]
        and data["methods"][0] in ROUTES
        and set(data["methods"]) <= set(METHODS) | set(ROUTES) | {"enginePaint"}
    )
    methods = data["methods"]
    assert data["sigma"] == 64 and not data["resident"]
    assert all(
        data["widths"][m]
        == {"minimax": 158, "write": 164, "tent": 166, "tent8": 166}.get(m, 162)
        for m in methods
    )
    info = data["pass"]
    stamps = info["stamps"]
    assert info["count"] == len(stamps) > 0
    assert info["mips"] == (0 if info.get("direct") else len(stamps))
    kinds = info.get("kinds", [17] * len(stamps))
    assert len(kinds) == len(stamps)
    if {"layer", "tent", "tent8"}.intersection(methods):
        assert info["direct"] and info["scaled"] > 0
    targets = info["targets"]
    shows = info["shows"]
    assert targets == sorted(targets) and shows == sorted(shows) and shows
    # An IOSurface is reused. Match only within its own submission window.
    handoff = {}
    next_target = {}
    for t, i in reversed(targets):
        show = next(
            (row for row in shows[bisect_left(shows, [t]) :] if row[1] == i), None
        )
        if show is not None and show[0] < next_target.get(i, math.inf):
            handoff[t] = show
        next_target[i] = t
    mirrors = defaultdict(list)
    for r in data["metal"]:
        if len(r) == 4:
            t, begin, end, show = r
            assert show <= t <= begin + 2 and begin <= end
            mirrors[show].append((begin, end))
    assert bool(mirrors) == info.get("mirror", False)
    counts, rejected = metal(data)
    print(
        info["device"],
        data["width"],
        "scene",
        data["scene"],
        "seed",
        data["seed"],
        "commands",
        counts,
    )
    blocks = defaultdict(lambda: defaultdict(list))
    for r in data["rows"]:
        m = r["method"]
        for j, g in enumerate(r["groups"]):
            start, work = r["buildStart"][j], r["work"][j]
            end = start + work
            routes = kinds[bisect_left(stamps, start) : bisect_left(stamps, end + 1)]
            frames = targets[
                bisect_left(targets, [start]) : bisect_left(targets, [end + 1])
            ]
            if (
                len(frames) != 1
                or frames[0][0] not in handoff
                or routes != ([ROUTES[m]] if m in ROUTES else [])
            ):
                rejected.add(g)
                continue
            show = handoff[frames[0][0]]
            if (show[2] if len(show) > 2 else 0) != int(
                m in ("layer", "tent", "tent8")
            ):
                rejected.add(g)
                continue
            shown = show[0]
            vsync = r["vsync"][j]
            finish = max(end, start + r["ready"][j], shown)
            values = {k: r[k][j] for k in ("gpu", "ready", "raster", "work")}
            values.update(
                layer=shown - start, build=finish - start, total=finish - vsync
            )
            if mirrors:
                if len(mirrors[shown]) != 1:
                    rejected.add(g)
                    continue
                first, last = mirrors[shown][0]
                values.update(
                    composite=last - first, mirrored=max(last, finish) - vsync
                )
            blocks[g][m].append(values)
    for g in rejected:
        blocks.pop(g, None)
    assert all(len(b[m]) == 4 for b in blocks.values() for m in methods)
    rounds = len(data["rows"]) // len(methods)
    print(
        "complete blocks",
        len(blocks),
        "of",
        rounds * data["samples"] // 4,
        "rejected",
        sorted(rejected),
    )
    assert len(blocks) >= rounds * data["samples"] // 4 * 0.9
    return [
        [b for g, b in blocks.items() if 4 * g // data["samples"] == r]
        for r in range(rounds)
    ]


def report(paths):
    runs = [load(p) for p in paths]
    methods = runs[0]["methods"]
    assert all(r["methods"] == methods for r in runs)
    for k in ("groups", "direct", "device"):
        assert all(r["pass"][k] == runs[0]["pass"][k] for r in runs)
    for key in ["scene", "width", "samples"]:
        assert len({r[key] for r in runs}) == 1
    assert len({r["pass"].get("intervals", 255) for r in runs}) == 1
    assert len({r["pass"].get("mirror", False) for r in runs}) == 1
    sessions = [match(run) for run in runs]
    print("ms, median across rounds then launches", *methods)
    metrics = ["total", "build", "gpu", "ready", "layer", "raster", "work"]
    if runs[0]["pass"].get("mirror"):
        metrics[:0] = ["mirrored", "composite"]
    for metric in metrics:

        def times(b, m, metric=metric):
            return [row[metric] for row in b[m]]

        def summary(stat):
            return [
                st.median(
                    st.median(
                        stat([v for b in batch for v in times(b, m)])
                        for batch in session
                    )
                    for session in sessions
                )
                / 1000
                for m in methods
            ]

        blocks = [b for session in sessions for batch in session for b in batch]
        deltas = [
            [st.median(times(b, methods[0])) - st.median(times(b, m)) for b in blocks]
            for m in methods[1:]
        ]
        print(
            metric,
            *(f"{x:.3f}" for x in summary(st.median)),
            f"| {methods[0]} block wins",
            *(sum(v < 0 for v in d) for d in deltas),
            "of",
            len(blocks),
            "| median paired delta",
            *(f"{st.median(d) / 1000:+.3f}" for d in deltas),
        )
        if metric in ("total", "mirrored"):
            print(
                "p95",
                *(
                    f"{x:.3f}"
                    for x in summary(
                        lambda vals: sorted(vals)[math.ceil(0.95 * len(vals)) - 1]
                    )
                ),
            )
            print(
                "over 16.67 ms",
                *(
                    sum(v > 1e6 / 60 for b in blocks for v in times(b, m))
                    for m in methods
                ),
                "of",
                len(blocks) * 4,
            )


if __name__ == "__main__":
    report([Path(p) for p in sys.argv[1:]])
