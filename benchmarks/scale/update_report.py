"""Exact local-area and transport checks, then 4K Metal timing medians."""

import csv
import json
import random
import sys
from collections import defaultdict
from itertools import product
from statistics import median

from banks import DEN, bank
from report import ROOT


def density():
    # Divide each integer kernel polynomial by 1 + z + z^2 + z^3.
    for levels in [4, 5, 7]:
        for row in bank(levels):
            w = row[:0:-1] + row
            q = []
            for v in w:
                q.append(v - sum(q[-3:]))
            assert len(q) == 23 and q[-3:] == [0] * 3
            assert min(q) >= 0 and 4 * sum(q) == DEN
            assert all(sum(w[phase::4]) == DEN // 4 for phase in range(4))
            assert all(sum(q[max(0, i - 3) : i + 1]) == v for i, v in enumerate(w))
    # The most distant horizontal offset whose product with a center
    # coefficient can exceed 1 code for a single whole-tile change.
    assert (
        max(
            i for row in bank(5) for i, h in enumerate(row) if h * row[0] * 255 > DEN**2
        )
        == 5
    )
    assert 128 * 255 <= 2 * 16384 < 129 * 255
    print("16 phase-balanced filters factor exactly, 128 pixels at tolerance 2")


def exhaustive_lower_bound():
    # For tiny one-row instances enumerate *all* subsets of queried pixels.
    # Old cells are the only measured statistics. A subset suffices iff
    # every remaining member of each old cell has the same new label
    # (including the discarded label), and all new pixels are queried.
    for b in range(2, 6):
        n = 3 * b
        for d in range(1, b):
            minimum = n
            for mask in range(1 << (n - d)):
                reads = mask.bit_count() + d
                if reads >= minimum:
                    continue
                for j in range(0, n, b):
                    labels = {
                        (x - d) // b
                        for x in range(j, j + b)
                        if x < d or not mask & (1 << (x - d))
                    }
                    if len(labels) > 1:
                        break
                else:
                    minimum = reads
            assert minimum == b + 2 * min(d, b - d)
    print("Query optimum verified by exhaustive subsets for 3 blocks, sizes 2 to 5")


def transport():
    rng = random.Random(81374)
    for count in [1, 2, 17, 120]:
        # Treat each value as one exact column sum. New content is
        # independent of the old viewport, even on direction reversal.
        frame = [rng.randrange(8161) for _ in range(count * 32)]

        def totals(frame):
            return [sum(frame[i : i + 32]) for i in range(0, len(frame), 32)]

        old = totals(frame)
        shifts = [s * d for d in range(1, 32) for s in (-1, 1)] * 4
        rng.shuffle(shifts)
        for step in shifts:
            new = [rng.randrange(8161) for _ in range(abs(step))]
            frame = frame[step:] + new if step > 0 else new + frame[:step]
            cell = 1 if step > 16 else -1 if step < -16 else 0
            r = step - cell * 32
            strips = []
            reads = 0
            for i in range(count):
                offset = i * 32 + (32 - r if r > 0 else 0)
                strips.append(sum(frame[offset : offset + abs(r)]))
                reads += abs(r)
            next_sums = []
            for i in range(count):
                j = i - 1 if r > 0 else i + 1
                if 0 <= j < count:
                    value = strips[i] + old[i + cell] - strips[j]
                else:
                    offset = i * 32 + (0 if r > 0 else -r)
                    value = strips[i] + sum(frame[offset : offset + 32 - abs(r)])
                    reads += 32 - abs(r)
                next_sums.append(value)
            assert next_sums == totals(frame)
            assert reads == 32 + (count - 1) * min(abs(step), 32 - abs(step))
            old = next_sums
    print("992 consecutive signed updates matched fresh sums and the query bound")


def native(step=None, axis="slide"):
    if step is None:
        tasks = set(
            product(["fresh", "tile", "halo", "rank"], ["prepare", "fixed", "moving"])
        )
        tasks.update(product(["bounded", "rankBound"], ["prepare", "fixed"]))
        tasks.update(product(["scroll", "scrollReuse"], ["prepare", "moving"]))
        tag = "updates"
    else:
        tasks = set(
            product(
                ["scroll", "exact", "slide", "minimax", "strip"], ["prepare", "moving"]
            )
        )
        tag = f"{axis}-{step}"
    results = defaultdict(list)
    errors = defaultdict(int)
    for process in range(1, 4):
        times = defaultdict(dict)
        peaks = {}
        with (ROOT / f"m3-{tag}-{process}.csv").open() as src:
            for row in csv.DictReader(src):
                m, _output = key = row["method"], row["output"]
                i = int(row["index"])
                assert key in tasks and int(row["radius"]) == 5
                us = float(row["us"])
                peak, total, changed = (
                    int(row[k]) for k in ("peak", "absolute", "changed")
                )
                if row["type"] == "timing":
                    assert 0 < us < 10000 and peak == total == changed == 0
                    assert i not in times[key]
                    times[key][i] = us
                else:
                    assert row["type"] == "check" and us == 0
                    assert (key, i) not in peaks and 0 <= peak <= 255
                    assert (
                        0 <= changed <= 3840 * 2160 * 4
                        and max(peak, changed) <= total <= peak * changed
                    )
                    if step and m in ("minimax", "scroll"):
                        assert peak <= (8 if m == "minimax" else 1)
                    elif m in ("bounded", "rank", "rankBound"):
                        assert peak <= 1
                    else:
                        assert peak == 0
                    peaks[key, i] = peak
                    errors[key] = max(errors[key], peak)
        assert set(peaks) == {
            (k, i) for k in tasks if k[1] != "prepare" for i in range(4)
        }
        for key in tasks:
            assert set(times[key]) == set(range(11))
            results[key].append(median(times[key].values()))
    print(tag, "microseconds, peak channel error, process medians")
    for key, values in sorted(results.items()):
        print(
            *key,
            round(median(values), 2),
            errors.get(key, "-"),
            [round(x, 1) for x in values],
        )
    if step:
        for m in ("scroll", "exact", "slide", "minimax"):
            ratios = [
                1 - a / b
                for a, b in zip(results["strip", "moving"], results[m, "moving"])
            ]
            print("strip savings vs", m, [round(100 * r, 1) for r in ratios])

    return (
        {
            m: [round(median(results[m, stage]), 2) for stage in ("prepare", "moving")]
            for m in ("scroll", "exact", "slide", "minimax", "strip")
        }
        if step
        else {}
    )


def cpu(kind):
    results = defaultdict(list)
    keys = set(
        product(
            ["vertical", "horizontal"],
            [1, 4, 8, 16, 31],
            ["dense", "reverse", "strip"],
            ["field", "draw"],
        )
    )
    for k in range(1, 4):
        runs = defaultdict(dict)
        with (ROOT / f"cpu-{kind}-{k}.csv").open() as f:
            for r in csv.DictReader(f):
                key = r["axis"], int(r["step"]), r["method"], r["output"]
                us = float(r["us"])
                i = int(r["round"])
                assert i not in runs[key] and 0 < us < 1e6
                runs[key][i] = us
        assert set(runs) == keys
        for key, values in runs.items():
            assert set(values) == set(range(11))
            results[key].append(median(values.values()))
    print("M3 CPU", kind, "field and draw microseconds, dense / reverse / strip")
    for axis, distance in product(["vertical", "horizontal"], [1, 4, 8, 16, 31]):
        print(
            axis,
            distance,
            *[
                round(median(results[axis, distance, m, o]), 1)
                for o in ("field", "draw")
                for m in ("dense", "reverse", "strip")
            ],
        )
        for m in ("dense", "reverse"):
            ratios = [
                1 - a / b
                for a, b in zip(
                    results[axis, distance, "strip", "draw"],
                    results[axis, distance, m, "draw"],
                )
            ]
            print("draw savings over", m, [round(100 * r, 1) for r in ratios])

    return {
        axis: {
            d: [
                round(median(results[axis, d, m, "draw"]), 2)
                for m in ("dense", "reverse", "strip")
            ]
            for d in (1, 4, 8, 16, 31)
        }
        for axis in ("horizontal", "vertical")
    }


if __name__ == "__main__":
    density()
    exhaustive_lower_bound()
    transport()
    cpu("scalar")
    records = {"cpu": cpu("scroll"), "horizontal": {}, "vertical": {}}
    native()
    for step in [1, 2, 4, 8, 16, 24, 28, 31]:
        records["horizontal"][step] = native(step)
        records["vertical"][step] = native(step, "vertical")
    js = (
        "/* Generated by benchmarks/scale/update_report.py */\nwindow.blurUpdates = "
        + json.dumps(records, indent=2)
        + ";\n"
    )
    asset = ROOT.parents[2] / "docs/updates-data.js"
    if "--write" in sys.argv:
        asset.write_text(js)
    else:
        assert asset.read_text() == js, "Regenerate with --write"
