"""Evaluate the previously frozen grid rule without refitting it."""
import csv,statistics,math,collections
from pathlib import Path
D=Path(__file__).resolve().parent
order=['seven12','sevenShared','sixShared','six13','four','fourShared','fourTile','sixTile']
pool=collections.defaultdict(lambda:collections.defaultdict(list))
num=0;checks=0
for run in ['holdA','holdB','holdC','holdD']:
 path=D/'Results'/run
 data=list(csv.DictReader((path/'timings.csv').open()))
 assert len(data)==7*8*32*2
 num+=len(data)
 qc=list(csv.DictReader((path/'checks.csv').open()))
 checks+=len(qc)
 assert len(qc)==7*2*7
 assert all(int(x['changed'])==0 for x in qc if x['mode'].endswith(('Shared','Tile')))
 assert max(int(x['max']) for x in qc)<=1
 prior=-1
 grouped=collections.defaultdict(list)
 for x in data:
  lo,hi=float(x['start']),float(x['end'])
  assert hi>lo>=prior-1e-7 and int(x['thermal'])<2
  prior=hi
  mode=x['mode'];i=int(x['round']);j=int(x['slot'])
  t=j if run in ('holdA','holdC') else 7-j
  assert mode==order[(i+(-t//2 if t%2==0 else (t+1)//2))%8]
  grouped[(x['grid'],x['stage'],mode)].append(i)
  if x['stage']=='full':pool[(int(x['width']),int(x['grid']))][mode].append(1000*(hi-lo))
 assert len(grouped)==7*2*8 and all(v==list(range(32)) for v in grouped.values())
res=[]
for (w,g),q in sorted(pool.items()):
 a,b=q['sixShared'],q['fourShared']
 assert len(a)==len(b)==64
 pred=(w/1920)**2*(4.10428142*(g/w)**2-0.31656178)
 delta=statistics.median(u-v for u,v in zip(a,b))
 ref=statistics.median(a);new=statistics.median(b)
 loss=max(-delta,0) if pred>0 else max(delta,0)
 res.append(dict(width=w,grid=g,predicted_ms=pred,paired_ms=delta,six_ms=ref,four_ms=new,selected=4 if pred>0 else 6,correct=int(pred*delta>=0),loss_ms=loss,alwaysSix_ms=max(0,delta),alwaysFour_ms=max(0,-delta)))
assert len(res)==14
with (D/'holdout.csv').open('w') as h:
 w=csv.DictWriter(h,fieldnames=list(res[0]));w.writeheader();w.writerows(res)
print(num,checks,'correct',sum(x['correct'] for x in res))
for k in ('loss_ms','alwaysSix_ms','alwaysFour_ms'):print(k,statistics.mean(x[k] for x in res),max(x[k] for x in res))
for r in res: print(*[round(x,4) for x in r.values()])
