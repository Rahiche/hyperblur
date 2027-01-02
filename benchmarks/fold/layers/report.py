"""Summaries from saved device records. Standard library Python 3.10+."""
import csv
import gzip
import math
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path

root = Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).with_name("results")

def pct(a,p=.95):
    return sorted(a)[math.ceil(p*len(a))-1]

def check(ok,msg):
    if not ok:
        raise ValueError(msg)

def session(key):
    folder=root/key
    frames=defaultdict(list)
    presents=defaultdict(list)
    names={}
    thermal=set()
    with gzip.open(folder/"session.csv.gz","rt") as f:
        for row in csv.reader(f):
            if row[0]=="device":
                print(key,*row[1:])
                size=int(row[-1])
            if row[0]=="frame":
                _,i,name,k,start,g0,g1,t=row
                i=int(i)
                check(names.setdefault(i,name)==name, "method switch within block")
                frames[i].append((int(k),float(start),1000*(float(g1)-float(g0))))
                thermal.add(t)
            if row[0]=="present":
                presents[int(row[1])].append((int(row[2]),float(row[3])))
    check(row==["done"],"Incomplete session")
    power=[]
    with open(folder/"power.csv") as f:
        for r in csv.DictReader(f):
            a={k:int(v) for k,v in r.items() if k!="hostTime"}
            check(a["PowerTelemetryErrorCount"]==0 and a["external"]==a["charging"]==1, "Power source")
            check(abs(a["SystemLoad"]+a["BatteryPower"]-a["SystemPowerIn"])<=2,"power balance")
            check(abs(a["SystemVoltageIn"]*a["SystemCurrentIn"]/1000-a["SystemPowerIn"])<20,"VI units")
            power.append(a)
    windows=[]
    for a,b in zip(power,power[1:]):
        n=b["SystemLoadAccumulatorCount"]-a["SystemLoadAccumulatorCount"]
        seconds=b["deviceTime"]-a["deviceTime"]
        check(n>0 and seconds>0,"monotone counters")
        load=(b["AccumulatedSystemLoad"]-a["AccumulatedSystemLoad"])/n/1000
        windows.append((a["deviceTime"],b["deviceTime"],load))
    print("Thermal codes",thermal,"telemetry windows",len(windows))
    print("index method GPU median/p95 ms, nonzero presents/s, zeros, gaps>25ms, interior W and J")
    agg=defaultdict(list)
    powers=defaultdict(list)
    steady=defaultdict(list)
    for i in sorted(frames):
        block=sorted(frames[i])
        presented=sorted(presents[i])
        check([x[0] for x in block]==list(range(size)),"frame coverage")
        check([x[0] for x in presented]==list(range(size)),"presentation coverage")
        times=[t for _,t in presented if t>0]
        valid=[v for _,_,v in block]
        check(all(v>0 for v in valid),"invalid GPU timestamp")
        fps=(len(times)-1)/(times[-1]-times[0])
        gaps=sum(b-a>.025 for a,b in zip(times,times[1:]))
        # Device telemetry publishes at coarse intervals. Drop mixed windows.
        inside=[(end-begin,w) for begin,end,w in windows
                if block[0][1]+1 <= begin and end<=block[-1][1]-1]
        watts=sum(d*w for d,w in inside)/sum(d for d,w in inside) if inside else None
        print(i,names[i],round(st.median(valid),4),round(pct(valid),4),round(fps,2),
              size-len(times),gaps,[(d,round(w,3),round(d*w,2)) for d,w in inside])
        agg[names[i]].extend(valid)
        steady[names[i]].extend(valid[120:])
        longest=max(b[1]-a[1] for a,b in zip(block,block[1:]))
        if longest>.1: print("Warning, submission gap in block",i,round(longest,4),"seconds")
        if watts: powers[names[i]].append(watts)
    for name,seq in agg.items():
        print(name, "GPU",round(st.median(seq),4),round(pct(seq),4),
              "W",round(st.mean(powers[name]),4) if powers[name] else None,
              "after frame 120",round(st.median(steady[name]),4))
    return agg,powers

for filename in ("check.csv","tune.csv"):
    if not (root/filename).exists(): continue
    with open(root/filename) as f:
        for r in csv.reader(f):
            if r[0]=="timing":
                a=list(map(float,r[4:]))
                print(filename,r[1],r[3],len(a),round(st.median(a),4),round(pct(a),4))
            elif r[0]=="difference":
                check(int(r[-1])<=1,"image mismatch")
                if r[3] in ("trimOver","sharedOver"):check(int(r[-1])==0,"lost pixels")
for key in ["energy","finish"]:
    if (root/key/"session.csv.gz").exists():
        session(key)
if (root/"bandwidth.csv").exists():
    values=defaultdict(list)
    with open(root/"bandwidth.csv") as f:
        for row in csv.DictReader(f):
            if row["method"]=="excluded": continue
            values[row["method"]].append((int(row["samples"]),float(row["readGBs"]),float(row["writeGBs"])))
    for name,a in values.items():
        samples=sum(row[0] for row in a)
        print(name,len(a),"bins",samples,"samples","read/write GB/s",
              *[round(sum(v[i]*v[0] for v in a)/samples,3) for i in (1,2)])
