"""Check the iPad study logs and summarize matched comparisons. Python 3.10+."""
import csv
import math
import statistics as st
import sys
from pathlib import Path

root = Path(__file__).with_name("results")
files = [Path(p) for p in sys.argv[1:]] or sorted(root.glob("*.csv"))
sigma = [12, 18, 24, 32, 36, 40, 48, 52, 64, 80]
med = st.median_low


def check(ok, message):
    if not ok:
        raise ValueError(message)


def stats(values):
    return f"{med(values):.4f}/{sorted(values)[math.ceil(.95*len(values))-1]:.4f}"


def timing(mode, rows):
    raw = {(int(w), int(float(s)), name): list(map(float, a))
           for w, s, name, *a in rows("raw")}
    reported = rows("gpu")
    widths = [2732] if mode == "ablate" else [1920, 2732]
    check(len(raw) == len(reported) == 40*len(widths), "incomplete timings")
    for w, s, name, p50, p95, thermal in reported:
        a = raw[int(w), int(float(s)), name]
        check(len(a) == 80 and min(a) > 0 and all(map(math.isfinite, a)), "sample")
        check(med(a) == float(p50) and sorted(a)[75] == float(p95), "quantile")
    if mode == "ablate":
        for s in sigma:
            print(s, *(f"{k}={med(raw[2732,s,k]):.3f}" for k in ["exact","bridge","cut","smol"]))
        return
    candidate = "balanced" if mode in ("confirm","retake") else "bridge"
    for w in widths:
        print(f"{w} px, GPU median/p95 ms, matched 10-frame blocks won vs each peer")
        win = [0, 0]
        ratios = [[], []]
        blocks = [0, 0]
        for s in sigma:
            a = raw[w, s, candidate]
            line = f"{s:2}  {candidate} {stats(a)}"
            for i, name in enumerate(("smol","dual")):
                b = raw[w, s, name]
                wins = sum(med(a[k:k+10]) < med(b[k:k+10]) for k in range(0,80,10))
                win[i] += med(a)<med(b)
                ratios[i].append(1-med(a)/med(b))
                blocks[i] += wins
                line += f"  {name} {stats(b)} {wins}/8"
            print(line)
        for i, name in enumerate(("smol","dual")):
            print(f"vs {name}: {win[i]}/10 rows, {blocks[i]}/80 blocks, "
                  f"median savings {st.median(ratios[i]):.1%}, "
                  f"range {min(ratios[i]):.1%} to {max(ratios[i]):.1%}")


def quality(mode, rows):
    methods = {"audit":["bridge","fold","smol","dual"],"ablate":["exact"],"confirm":["balanced"]}[mode]
    for name in methods:
        def take(kind):
            return [[float(s), *map(float, v)] for s, k, *v in rows(kind) if k == name]
        edges, lights, sweeps = take("edge"), take("light"), take("sweep")
        check([x[0] for x in edges] == [x[0] for x in lights] == sigma, "missing strength")
        check(len(sweeps)==8, "missing sweep")
        spread = max(abs(e[1]/e[0]-1) for e in edges)
        check(spread < .02, "spread outside 2%")
        print(name, f"max width error {spread:.3%}, edge MAE {st.mean(x[2] for x in edges):.6f}, "
              f"peak {max(x[3] for x in edges):.6f}, sweep peak/RMS {sweeps[0][1]:.6f}/{sweeps[0][3]:.6f}")
        print(f"  point half-L1 mean {st.mean(x[5] for x in lights):.6f}, "
              f"worst mass error {max(x[1] for x in lights):.4%}, "
              f"centroid {max(x[2] for x in lights):.6f} px")
        if mode == "ablate":
            continue
        data = take("image")
        check(len({(x[0],x[1]) for x in data})==30, "missing image")
        for label, subset in [("photos", [x for x in data if x[1]<2]), ("test", [x for x in data if x[1]==2])]:
            print(f"  {label} MAE 8-bit {st.mean(x[2] for x in subset):.6f}, "
                  f"peak {max(x[3] for x in subset):.6f}, "
                  f"half MAE {st.mean(x[5] for x in subset):.6f}, RMS {math.sqrt(st.mean(x[6]**2 for x in subset)):.6f}")


def animation(rows):
    check(len(rows("oracle")) == 8, "missing oracle")
    print("worst port residual", max(float(r[3]) for r in rows("oracle")))
    for width in ["1920", "2732"]:
        for name in ["balanced","fold","smol","dual"]:
            frames = [r for r in rows("moving") if r[0]==width and r[3]==name]
            check([int(r[1]) for r in frames]==list(range(240)), "motion sequence")
            print(width, name, "GPU ms, setup us, wall ms",
                  *(stats([float(r[i]) for r in frames]) for i in [4,5,6]))


for file in files:
    with file.open() as f:
        data = list(csv.reader(f))

    def rows(tag):
        return [r[1:] for r in data if r and r[0]==tag]

    check(len(rows("device")) == len(rows("done")) == 1, f"incomplete log {file}")
    mode = rows("device")[0][-1]
    print(*rows("device")[0])
    if mode in ["race","repeat","confirm","retake","ablate"]:
        timing(mode, rows)
    if mode in ["audit","ablate","confirm"]:
        quality(mode, rows)
    if mode == "motion":
        animation(rows)
    if mode == "matched":
        check(len(rows("matched"))==320, "missing matched photo scores")
        for w in ["1920", "2732"]:
            values = {(p,f,s,k): (float(mae),float(peak),float(high),float(delta) if delta else None)
                      for size,p,f,s,k,mae,peak,high,delta in rows("matched") if size==w}
            check(len(values)==160, "duplicate matched keys")
            for name in ["balanced", "fold", "smol", "dual"]:
                items = [v for (_,_,_,k),v in values.items() if k==name]
                print(w, name, "8-bit MAE, max, half MAE, temporal MAE",
                      f"{st.mean(a[0] for a in items):.6f} {max(a[1] for a in items):.6f}",
                      f"{st.mean(a[2] for a in items):.6f}",
                      f"{st.mean(a[3] for a in items if a[3] is not None):.6f}")
                if name in ("smol","dual"):
                    print("Fold II wins over",name, "on these MAEs",
                          *[sum(v[i]<values[p,f,s,name][i] for (p,f,s,k),v in values.items()
                                if k=="balanced" and v[i] is not None) for i in (0,2,3)])
