#!/usr/bin/env python3
"""Summarize ordered Metal drawables without crossing trial boundaries."""
from collections import defaultdict
import csv
from math import ceil, floor
import statistics
import sys


def quantile(series, p):
    if not series:
        return float("nan")
    x = (len(series) - 1) * p
    s = sorted(series)
    return s[floor(x)] + (s[ceil(x)] - s[floor(x)]) * (x - floor(x))


def summarize(blocks):
    gpu, gaps, missing, count = [], [], 0, 0
    misses = 0
    for block in blocks:
        fps = int(block[0]["requested_fps"])
        gpu += [float(r["gpu_ms"]) for r in block if r["gpu_ms"]]
        presentations = [float(r["presented_s"] or 0) for r in block]
        times = sorted(set(t for t in presentations if t > 0))
        part = [b - a for a, b in zip(times, times[1:])]
        gaps += part
        misses += max(0, floor(sum(part) * fps + .5) - len(part))
        missing += len(presentations) - len(times)
        count += len(block)
    return dict(submitted=count, unshown=missing, missing_gpu=count-len(gpu),
                fps=f'{len(gaps) / sum(gaps):.2f}' if gaps else '-',
                missed=misses, intervals=len(gaps),
                gap_max_ms=f'{1000 * max(gaps):.2f}' if gaps else '-',
                gpu_p50=f'{quantile(gpu,.5):.3f}', gpu_p95=f'{quantile(gpu,.95):.3f}',
                gpu_p99=f'{quantile(gpu,.99):.3f}', gpu_max=f'{quantile(gpu,1):.3f}',
                gpu_over_budget=sum(t > 1000/fps for t in gpu))


def read(path):
    by_phase = defaultdict(list)
    by_filter = defaultdict(list)
    with open(path) as handle:
        for row in csv.DictReader(handle):
            by_phase[(int(row['levels']), row['filter'], int(row['segment']))].append(row)
    for (levels, name, phase), block in by_phase.items():
        by_filter[levels, name].append(block)
        yield dict(levels=levels, method=name, segment=phase, **summarize([block]))
    for (levels, name), blocks in sorted(by_filter.items()):
        yield dict(levels=levels, method=name, segment='pooled', **summarize(blocks))


if __name__ == '__main__':
    rows = list(read(sys.argv[1]))
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)
