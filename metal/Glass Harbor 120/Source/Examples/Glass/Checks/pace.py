"""Summarize actual drawable presentation times saved by Glass Harbor."""
import csv
import math
from statistics import mean, median
import sys


def stats(values):
    if len(values) < 2:
        return "unavailable"
    gaps = sorted(1000 * (b - a) for a, b in zip(values, values[1:]))

    def percentile(percent):
        return gaps[math.ceil(len(gaps) * percent / 100) - 1]

    return (
        f"{1000 / mean(gaps):.2f} fps | p50 {median(gaps):.3f}, "
        f"p95 {percentile(95):.3f}, p99 {percentile(99):.3f}, max {max(gaps):.3f} ms"
    )


def inspect(path):
    with open(path, newline="") as file:
        rows = list(csv.DictReader(file))
    print(len(rows), "presentation callbacks")
    for segment in range(6):
        section = [r for r in rows if int(r["segment"]) == segment]
        if not section:
            print(segment, "no callbacks")
            continue
        row = section[0]
        stamps = sorted(
            float(r["presented_s"]) for r in section if float(r["presented_s"]) > 0
        )
        times = sorted(float(r["animation_clock_s"]) for r in section)
        print(
            segment, row["filter"], row["bubbles"], "bubbles at",
            row["width"] + "×" + row["height"], "target", row["requested_fps"],
            "panel", row["display_max_hz"], "samples", len(stamps),
            "zeros", len(times) - len(stamps)
        )
        print("  presented", stats(stamps))
        print("  scheduled", stats(times))


if __name__ == "__main__":
    for filename in sys.argv[1:]:
        inspect(filename)
