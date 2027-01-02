import csv
import sys
from collections import defaultdict
from math import ceil
from statistics import median

for file in sys.argv[1:]:
    data = defaultdict(list)
    with open(file) as f:
        for r in csv.DictReader(f):
            if int(r["frame"]) >= 0:
                data[r["method"]].append(
                    [
                        float(r[k])
                        for k in ["gpu_us", "encode_us", "wall_us", "prepare_us", "thermal"]
                    ]
                )
    print(file, "  n  GPUmed p95  enc wall  prep maxTherm")
    for method, rows in sorted(data.items(), key=lambda i: median(v[0] for v in i[1])):
        g, e, w, p, t = zip(*rows)
        pct = sorted(g)[ceil(0.95 * len(g)) - 1]
        print(
            f"{method:18}{len(rows):4d} {median(g):6.1f} {pct:6.1f} "
            f"{median(e):5.1f} {median(w):6.1f} {median(p):6.1f} {int(max(t))}"
        )
