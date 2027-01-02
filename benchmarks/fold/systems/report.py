"""Recompute the main results with Python 3.10+ stdlib. No timing thresholds."""
import csv
import math
import sys
from pathlib import Path
from statistics import mean, median
from collections import Counter

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name("results")
names = "tile balanced fold compact prior smol dual mps borrow".split()
baseline = names[1:-1]
dimensions = [(1280, 720), (1920, 1080), (1179, 2556), (2732, 2048), (3840, 2160)]
scenes = "list neon dots bridge ramp boston alpine plane".split()
suite = {(str(w),str(h),scene,str([28,40,56,80][(i+j)%4]))
         for i,(w,h) in enumerate(dimensions) for j,scene in enumerate(scenes)}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read(key):
    with (root / (key + ".csv")).open() as file:
        rows = list(csv.reader(file))
    require(rows[0][0] == "device" and rows[0][-1] == key and rows[-1] == ["done"], key)
    return rows[1:-1]


def p95(a):
    return sorted(a)[math.ceil(.95*len(a))-1]


timing = {}
owned, live, io = {}, {}, {}
thermal = Counter()
for run in ("borrow","reverse"):
    for kind,*x in read(run):
        if kind == "io":
            io[x[0]] = int(x[2])
            continue
        require(kind == "block",kind)
        key = tuple(x[:4])
        name = x[4]
        seq = list(map(float,x[9:]))
        require(len(seq)==45 and all(math.isfinite(t) and t>0 for t in seq),x[:6])
        thermal[tuple(x[7:9])] += 1
        k = (run,key)
        require(name not in timing.setdefault(k,{}),k)
        timing[k][name] = seq
        for costs, size in [(owned,int(x[5])),(live,int(x[6]))]:
            require(costs.setdefault((key,name),size)==size, "allocation mismatch")
        require((int(x[6])==0)==(name=="mps"),"unknown memory")
    require({key for r,key in timing if r==run}==suite,run)
require(all(set(a)==set(names) for a in timing.values()),"methods")
print("GPU medians of block medians (ms)",*names)
for w,h in dimensions:
    keys = [key for key in suite if int(key[0])==w]
    for run in ("borrow","reverse","both"):
        subset = [a for (r,k),a in timing.items() if k in keys and run in ("both",r)]
        print(w,run,*[f"{median(median(a[n]) for a in subset):.3f}" for n in names])
        if run=="both":
            print(w,"p95",*[f"{median(p95(a[n]) for a in subset):.3f}" for n in names])
    print(w,"KiB I/O",io[str(w)]//1024)
    for kind,mem in [("owned",owned),("live",live)]:
        print(w,kind,"KiB",*[f"{min(mem[k,n] for k in keys)//1024}-{max(mem[k,n] for k in keys)//1024}"
                             if n!="mps" else "?" for n in names])
        ratios=[min(mem[k,n] for n in baseline if n!="mps")/mem[k,"borrow"] for k in keys]
        print("min scratch ratio",min(ratios))
print("Thermal before/after",thermal)
for n in baseline+["tile","fastest"]:
    ratios=[]
    saving=[]
    for (run,k),a in timing.items():
        competitor = min(baseline,key=lambda x:median(a[x])) if n=="fastest" else n
        ratios.append(median(a[competitor])/median(a["borrow"]))
        if competitor!="mps":
            saving.append(1-(io[k[0]]+owned[k,"borrow"])/(io[k[0]]+owned[k,competitor]))
    print(n,"wins",sum(q>1 for q in ratios),"of",len(ratios),"median speed ratio",
          round(median(ratios),4),"range",round(min(ratios),3),round(max(ratios),3),
          "median I/O-inclusive saving", round(median(saving),5) if saving else "?")
print("Fastest baseline",Counter(min(baseline,key=lambda n:median(a[n])) for a in timing.values()))
winners = [(k,min(baseline,key=lambda n:median(a[n])),a) for (_,k),a in timing.items()]
for label,cost in [("owned",owned),("live",live)]:
    values=[cost[k,n]/cost[k,"borrow"] for k,n,_ in winners if n!="mps"]
    print("Fastest known",label,"ratio min/median/max",min(values),median(values),max(values))
print("Time penalty vs fastest",median(median(a["borrow"])/median(a[n])-1 for k,n,a in winners))
images={}
widths={}
for kind,*x in read("proof"):
    if kind=="image":
        images[tuple(x[:4]),x[4],int(x[5])]=list(map(float,x[6:]))
    if kind=="width":
        widths[int(x[0]),x[1]]=list(map(float,x[2:]))
print("Image error MAE, peak, mean signed, delta MAE, max change vs tile, worst width %, edge jump")
for n in names:
    a=[images[key,n,t] for key in suite for t in (0,1)]
    require(all(math.isfinite(u) for row in a for u in row),n)
    b=[mean(r[0] for r in a),max(r[1] for r in a),mean(r[2] for r in a),
       mean(r[3] for r in a[1::2]),max(r[4] for r in a),
       max(100*abs(widths[s,n][0]/s-1) for s in (28,40,56,80)),
       max(widths[s,n][2] for s in (28,40,56,80))]
    print(n,*[round(v,5) for v in b])
drift=read("drift")
require(sum(r[0]=="poison" and r[-1]=="ok" for r in drift)==3,"poisoning")
require(sum(r[0]=="step" for r in drift)==274,"sweep count")
print("Maximum change in error over sweep",max(float(r[-1]) for r in drift if r[0]=="step"))
print("Moving square mean rel. half-L1, worst mass, centroid, code error, alpha difference")
for n in names:
    a=[list(map(float,r[3:])) for r in drift if r[0]=="square" and r[2]==n]
    require(len(a)==4,n)
    print(n,round(mean(r[0] for r in a),6),*[max(r[i] for r in a) for i in range(1,5)])
print("Checks passed")
