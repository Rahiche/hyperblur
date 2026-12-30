"""Check the transport information bounds and summarize raw 4K GPU results."""

from collections import Counter, defaultdict
from itertools import product
from statistics import median
import csv
import json
import sys

from banks import DEN, bank
from report import ROOT


def radius(weights):
    """Twice the minimax uncertainty for samples in [0,1] of known sum."""
    if not weights:
        return 0
    mid = sorted(weights)[len(weights) // 2]
    return sum(abs(v - mid) for v in weights)


def check_queries():
    # Enumerate the indistinguishability classes rather than assuming
    # recovery is linear. Two old cells, one independent new pixel.
    # Label 0 means discarded, 1 and 2 name output cells.
    checked = 0
    for mapping in product(range(3), repeat=5):
        ids = [i for i, label in enumerate(mapping) if label] + [5]
        lost = [mapping[:3], mapping[3:]]
        expected = len(ids) - sum(max(Counter(g).values()) for g in lost if 0 not in g)
        best = len(ids)
        for read in product((0, 1), repeat=len(ids)):
            queries = [i for i, bit in zip(ids, read) if bit]
            bins = {}
            for values in product((0, 1), repeat=6):
                seen = (
                    sum(values[:3]),
                    sum(values[3:5]),
                    *(values[i] for i in queries),
                )
                outputs = tuple(
                    sum(values[i] for i in ids if (mapping + (1,))[i] == j)
                    for j in (1, 2)
                )
                bins.setdefault(seen, []).append(outputs)
            diameter = max(
                max(v) - min(v) for group in bins.values() for v in zip(*group)
            )
            model = max(
                sum(
                    radius([int(mapping[i] == j) for i in group if i not in queries])
                    for group in (range(3), range(3, 5))
                )
                + (5 not in queries and j == 1)
                for j in (1, 2)
            )
            assert diameter == model
            if diameter == 0:
                best = min(best, len(queries))
            checked += 1
        assert best == expected
    print(checked, "query subsets on 243 masks, all match binary output diameters")
    # Exhaustive weighted scalar tests, including signed coefficients.
    for w in product(range(-1, 3), repeat=5):
        buckets = defaultdict(list)
        for x in product(range(2), repeat=5):
            buckets[sum(x)].append(sum(a * b for a, b in zip(w, x)))
        assert max(max(v) - min(v) for v in buckets.values()) == radius(w)


def check_midpoints():
    # One row of each 8x8 cell. Enumeration includes both travel directions
    # and all possible binary data inside three consecutive cells. For each
    # fixed triple of stored sums, the adjacent strip transfers have a
    # common midpoint even for output weights with different signs.
    for s in (4, 8):
        for d in range(s + 1):
            strips = defaultdict(set)
            for bits in product((0, 1), repeat=s):
                strips[sum(bits)].add(sum(bits[:d]))
            for z, values in strips.items():
                assert values == set(range(max(0, z + d - s), min(z, d) + 1))
            for cells in product(range(s + 1), repeat=3):
                # Two output cells, weighted by 2 and 5. The shared
                # central strip appears with opposite signs.
                def output(v):
                    a, b, c = v
                    return 2 * (cells[0] - a + b) + 5 * (cells[1] - b + c)

                choices = [strips[z] for z in cells]
                possible = [output(v) for v in product(*choices)]
                midpoint = output([(min(v) + max(v)) / 2 for v in choices])
                assert 2 * midpoint == min(possible) + max(possible)
            assert max(max(v) - min(v) for v in strips.values()) == min(d, s - d)
            assert max(
                abs(x * s - z * d) for z, v in strips.items() for x in v
            ) == d * (s - d)
        for z in range(s + 1):
            transfer = [max(0, z + d - s) + min(z, d) for d in range(s + 1)]
            assert transfer[0] == 0 and transfer[-1] == 2 * z
            assert all(0 <= b - a <= 2 for a, b in zip(transfer, transfer[1:]))
    print("Feasible strip sums, shared midpoint and one-step increments verified")


def check_pan():
    # Store disjoint s by s sums. Count pixels of each source cell
    # contributing to each shifted 32px interval in one dimension.
    for levels in [4, 5, 7]:
        for h in bank(levels):
            row = h[:0:-1] + h
            assert sum(row) == DEN and all(a >= b for a, b in zip(h, h[1:]))
            for step in (4, 8):
                for d in range(-step // 2, step // 2 + 1):

                    def coeff(x):
                        i = x // 32
                        return row[i] if 0 <= i < len(row) else 0

                    cells = [
                        [coeff(x + k - d) for k in range(step)]
                        for x in range(-32, 32 * (len(row) + 1), step)
                    ]
                    optimum = sum(radius(g) for g in cells)
                    snapped = sum(
                        sum(abs(c - coeff(x)) for c in g)
                        for x, g in zip(range(-32, 32 * (len(row) + 1), step), cells)
                    )
                    assert optimum == snapped == 2 * abs(d) * h[0]
        print(
            levels,
            "levels, maximum ideal codes per axial pixel",
            max(h[0] for h in bank(levels)) * 255 / (DEN * 32),
        )


CASES = [
    (1, 1, 0),
    (4, 3, 0),
    (12, 9, 0),
    (29, 30, 0),
    (4, 3, 1),
    (0, 4, 1),
    (1, 1, 2),
    (4, 3, 2),
    (12, 9, 2),
    (29, 30, 2),
]
METHODS = ("exact", "dense", "minimax", "pair", "split", "cap")


def native():
    records = defaultdict(list)
    peaks = defaultdict(int)
    for launch in (1, 2, 3):
        timing = defaultdict(dict)
        checks = defaultdict(dict)
        with (ROOT / f"m3-transport-{launch}.csv").open() as f:
            for raw in csv.DictReader(f):
                kind, x, y, e, m, draw, index, us, peak, total, error, debt, carried = (
                    raw.values()
                )
                x, y, e, draw, index, peak, total, error, debt, carried = map(
                    int, (x, y, e, draw, index, peak, total, error, debt, carried)
                )
                case = (x, y, e)
                assert case in CASES + [(1, 1, 3)] and m in METHODS
                if kind == "timing":
                    assert case in CASES and draw in (0, 1) and 0 < float(us) < 50000
                    t = timing[case, m, draw]
                    assert index not in t and not any(
                        [peak, total, error, debt, carried]
                    )
                    t[index] = float(us)
                    continue
                assert kind == "check" and draw == 1 and float(us) == 0
                rows = checks[case, m]
                assert (
                    index not in rows and 0 <= peak <= total <= peak * 3840 * 2160 * 4
                )
                assert (
                    0 <= debt <= 8
                    and 0 <= error <= 255 * debt
                    and 0 <= carried <= 120 * 67
                )
                if m != "cap" or e < 2:
                    assert debt == error == carried == 0
                if m in ("pair", "split", "exact") or (m == "cap" and e < 2):
                    assert peak == 0
                elif m == "cap":
                    assert peak <= (3 if e == 3 else 1)
                rows[index] = (peak, error, debt)
                peaks[case, m] = max(peak, peaks[case, m])
        for case, m in product(CASES + [(1, 1, 3)], METHODS):
            rows = checks[case, m]
            assert sorted(rows) == list(range(20 if m == "cap" else 4))
            if case[2] == 3 and m == "cap":
                assert max(v[1] for v in rows.values()) == 8 * 255
                assert {v[2] for v in rows.values()} >= {3, 5, 8}
        for case, m, draw in product(CASES, METHODS, (0, 1)):
            times = timing[case, m, draw]
            assert sorted(times) == list(range(11))
            records[case, draw, m].append(round(median(times.values()), 3))
    data = []
    for case in CASES:
        row = dict(case=case, peak=[peaks[case, m] for m in METHODS])
        for draw, key in enumerate(["prepare", "full"]):
            row[key] = [records[case, draw, m] for m in METHODS]
        data.append(row)
        print(case, " ".join(f"{median(x):.0f}" for x in row["full"]), row["peak"])
    for label, cases in [("split", CASES[:6]), ("cap", CASES[6:])]:
        for other in METHODS:
            if label == other:
                continue
            ratios = [
                100 * (1 - a / b)
                for case in cases
                for a, b in zip(records[case, 1, label], records[case, 1, other])
            ]
            print(
                label,
                other,
                sum(x > 0 for x in ratios),
                "/",
                len(ratios),
                "savings %",
                *[round(f(ratios), 1) for f in (min, median, max)],
            )
    return data


if __name__ == "__main__":
    check_queries()
    check_pan()
    check_midpoints()
    payload = (
        "// Generated by benchmarks/scale/transport_report.py\nwindow.blurTransport = "
        + json.dumps(native(), separators=(",", ":"))
        + ";\n"
    )
    path = ROOT.parents[2] / "docs/transport-data.js"
    if "--write" in sys.argv:
        path.write_text(payload)
    else:
        assert path.read_text() == payload
