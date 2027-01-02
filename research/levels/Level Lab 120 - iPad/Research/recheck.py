"""Reconstruct calibration, read the two launch orders separately and flag practical ties."""
import csv,statistics as st,math
from pathlib import Path
assert __debug__
base=Path(__file__).resolve().parent
def rows(p):
 with (base/p).open() as f: return list(csv.DictReader(f))
fit=[q for q in rows('contrasts.csv') if q['output']=='1920' and q['stage']=='full' and q['reference']=='sixShared' and q['candidate']=='fourShared']
assert len(fit)==4
x=[(int(q['grid'])/1920)**2 for q in fit]
y=[float(q['pairedSavingMs']) for q in fit]
a,b=st.linear_regression(x,y)
print('calibration',a,b,math.sqrt(-b/a))
assert abs(a-4.10428142)<1e-7 and abs(b+0.31656178)<1e-7
hold=rows('holdout.csv')
def values(name,g):
 r=[q for q in rows('Results/'+name+'/timings.csv') if int(q['grid'])==g and q['stage']=='full']
 def data(m):
  d=[1000*(float(i['end'])-float(i['start'])) for i in r if i['mode']==m];assert len(d)==32;return d
 return st.median(u-v for u,v in zip(data('sixShared'),data('fourShared')))
for row in hold:
 names=['holdA','holdB'] if row['width']=='2560' else ['holdC','holdD']
 v=[values(n,int(row['grid'])) for n in names]
 row['first']=v[0];row['reverse']=v[1]
 print(row['width'],row['grid'],*(round(u,4) for u in v))
with (base/'orders.csv').open('w') as f:
 w=csv.DictWriter(f,fieldnames=list(hold[0]));w.writeheader();w.writerows(hold)
for tau in [0.0,0.02,0.05,0.1]:
 chosen=[row for row in hold if abs(float(row['paired_ms']))>tau]
 print(tau,sum(int(q['correct']) for q in chosen),'/',len(chosen),'agree in sign across launches',sum(q['first']*q['reverse']>0 for q in chosen))
