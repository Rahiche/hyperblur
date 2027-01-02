import csv
import statistics as m
import sys
from pathlib import Path

for name in sys.argv[1:]:
    rows = list(
        csv.DictReader(Path("results/" + name + ".csv").read_text().splitlines())
    )
    for label in sorted({a["method"] for a in rows}):
        g = [
            a
            for a in rows
            if a["method"] == label
            and int(a["trial"]) == max(int(i["trial"]) for i in rows)
        ]
        if g:
            print(
                label,
                len(g),
                round(m.median(float(r["total_ms"]) for r in g), 2),
                sum(int(r["diff"]) for r in g),
                sum(int(r["enhanced"]) < 0 for r in g),
            )
