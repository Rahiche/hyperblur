"""Check the saved logs with stock Python 3.10+. Also accepts raw devicectl output."""
import csv
import math
import statistics
import sys
from pathlib import Path


def require(test, where):
    if not test:
        raise ValueError(where)


def check(file):
    with file.open() as f:
        rows = list(csv.reader(f))

    def of(kind):
        return [r[1:] for r in rows if r and r[0] == kind]

    require(len(of("device")) == 1 and len(of("done")) == 1, f"{file} incomplete")
    print(file.name, *of("device")[0])
    strengths = {"12", "24", "36", "40", "52", "64", "80"}
    methods = {r[1] for r in of("spread")}
    require({"fold", "compact", "mps"} <= methods, "missing control")
    require(len(of("spread")) == len(strengths)*len(methods), "missing spreads")
    for s, method, arg, width in of("spread"):
        require(abs(float(width)/int(s)-1) < .02, (s, method, arg, width))
    if of("time"):
        data = {(size, s, method): list(map(float, samples))
                for size, s, method, *samples in of("samples")}
        require(len(data) == len(of("time")) == 14*len(methods), "need a full run")
        for size, s, method, median, tail, _, _ in of("time"):
            a = sorted(data[size, s, method])
            require(len(a) == 80 and min(a) > 0 and all(map(math.isfinite, a)), "bad samples")
            require(a[39] == float(median) and a[75] == float(tail), "incorrect quantile")
        median = statistics.median_low
        for size in ["1920x1080", "2732x2048"]:
            print(size, "sigma   Fold     MPS   saved   matched wins   prior  compact")
            for s in sorted(strengths, key=int):
                a, b = data[size, s, "fold"], data[size, s, "mps"]
                wins = sum(x < y for x, y in zip(a, b))
                prior = median(data.get((size, s, "prior"), [math.nan]))
                compact = median(data[size, s, "compact"])
                print(f"{s:>15} {median(a):7.3f} {median(b):7.3f} "
                      f"{1-median(a)/median(b):7.1%} {wins:9}/80     {prior:6.3f} {compact:7.3f}")
        return
    # Regression limits for this experiment, not human visibility thresholds.
    for kind, count in [("motion", 7), ("sweep", 8), ("photo", 14)]:
        require(len(of(kind)) == count*len(methods), f"missing {kind}")
    require(len(of("point")) == 14, "missing point tests")
    for method, s, edge, jump, comb, alpha in of("motion"):
        if method == "fold":
            require(float(edge) < 1.5 and float(jump) < 1.5, ("edge", s))
            require(int(comb) <= 1 and int(alpha) == 0, ("flat", s))
    for method, s, jump, where in of("sweep"):
        if method == "fold":
            require(float(jump) < 1.5, ("sweep", s, where))
    for method, s, mass, drift, error, spread in of("point"):
        if method == "fold":
            require(float(mass) < .01 and float(drift) < .1, ("point", s))
            require(float(error) < .01 and float(spread) < .01, ("PSF", s))
    for method in sorted(methods):
        photos = [(float(e), float(p), float(b)) for _, _, m, e, p, b in of("photo")
                  if m == method]
        mae, peak, bias = zip(*photos)
        print(f"{method:8} photo MAE {statistics.mean(mae):.4f}  worst {max(peak):.3f}"
              f"  max absolute mean bias {max(map(abs, bias)):.4f}")
        if method == "fold":
            require(max(mae) < .35 and max(peak) < 2, "photo")
    print("quality checks passed")


if __name__ == "__main__":
    paths = [Path(p) for p in sys.argv[1:]] or sorted(Path(__file__).with_name("results").glob("*.csv"))
    require(paths, "no measurements")
    for path in paths:
        check(path)
