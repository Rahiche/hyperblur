"""Join Flutter frames, GPU completion and Flutter's Core Animation handoff."""

import math
import statistics as st
import sys
from bisect import bisect_left
from collections import defaultdict
from pathlib import Path

from live_report import load, metal

METHODS = ["chip", "stable", "minimax", "engine"]


def match(data):
    assert data["action"] == "live" and data["paired"] and data["methods"] == METHODS
    assert data["sigma"] == 64 and not data["resident"]
    assert data["widths"]["stable"] == 162
    info = data["pass"]
    stamps = info["stamps"]
    assert info["count"] == len(stamps) > 0
    assert info["mips"] == (0 if info.get("direct") else len(stamps))
    targets = info["targets"]
    shows = info["shows"]
    assert targets == sorted(targets) and shows == sorted(shows) and shows
    # An IOSurface is reused. Match only within its own submission window.
    handoff = {}
    next_target = {}
    for t, i in reversed(targets):
        show = next((x for x, k in shows[bisect_left(shows, [t]) :] if k == i), None)
        if show is not None and show < next_target.get(i, math.inf):
            handoff[t] = show
        next_target[i] = t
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
            n = bisect_left(stamps, end + 1) - bisect_left(stamps, start)
            frames = targets[
                bisect_left(targets, [start]) : bisect_left(targets, [end + 1])
            ]
            if len(frames) != 1 or frames[0][0] not in handoff or n != int(m == "chip"):
                rejected.add(g)
                continue
            shown = handoff[frames[0][0]]
            vsync = r["vsync"][j]
            finish = max(start + r["ready"][j], shown)
            values = {k: r[k][j] for k in ("gpu", "ready", "raster", "work")}
            values.update(
                layer=shown - start, build=finish - start, total=finish - vsync
            )
            blocks[g][m].append(values)
    for g in rejected:
        blocks.pop(g, None)
    assert all(len(b[m]) == 4 for b in blocks.values() for m in METHODS)
    rounds = len(data["rows"]) // len(METHODS)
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
    for key in ["scene", "width", "samples"]:
        assert len({r[key] for r in runs}) == 1
    sessions = [match(run) for run in runs]
    print("ms, median across rounds then launches", *METHODS)
    for metric in ("total", "build", "gpu", "ready", "layer", "raster", "work"):

        def times(b, m):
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
                for m in METHODS
            ]

        blocks = [b for session in sessions for batch in session for b in batch]
        deltas = [
            [st.median(times(b, "chip")) - st.median(times(b, m)) for b in blocks]
            for m in METHODS[1:]
        ]
        print(
            metric,
            *(f"{x:.3f}" for x in summary(st.median)),
            "| chip block wins",
            *(sum(v < 0 for v in d) for d in deltas),
            "of",
            len(blocks),
            "| median paired delta",
            *(f"{st.median(d) / 1000:+.3f}" for d in deltas),
        )
        if metric == "total":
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
                    for m in METHODS
                ),
                "of",
                len(blocks) * 4,
            )


if __name__ == "__main__":
    report([Path(p) for p in sys.argv[1:]])
