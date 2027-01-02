import csv,sys
from statistics import median as med
from collections import defaultdict
for p in sys.argv[1:]:
 d=defaultdict(list)
 for a in csv.DictReader(open(p)):
    d[(a['scene'],a['width'],a['sigma'],a['method'])].append(float(a['ms']))
 print(p)
 names=sorted(set(x[3] for x in d));print(*names)
 for s in sorted(set(x[2] for x in d)):
    print(s,*[round(med([med(q) for x,q in d.items() if x[2]==s and x[3]==m]),3) for m in names])
