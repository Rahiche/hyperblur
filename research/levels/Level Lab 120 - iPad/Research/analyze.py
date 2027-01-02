"""Summarize balanced timing sequences, grouping only like tests. Requires NumPy."""
import numpy as np,csv,itertools,collections
from pathlib import Path
assert __debug__
base=Path(__file__).resolve().parent
def read(p):
 with p.open() as f:return list(csv.DictReader(f))
def save(p,seq):
 with (base/p).open("w",newline="") as f:
  w=csv.DictWriter(f,fieldnames=list(seq[0]));w.writeheader();w.writerows(seq)
rng=np.random.default_rng(48219)
tot=0;comp=[];summ=[];qc=[]
for group,pairs in [('factorial',[('fwd','rev'),('uhd','uhdrev')]),('matched',[('matchedA','matchedB'),('matchedU','matchedV')])]:
 for names in pairs:
  times={}
  for name in names:
   d=base/'Results'/name
   assert (d/'done.txt').read_text()=='complete'
   s=read(d/'timings.csv')
   assert 'Apple M1 GPU' in (d/'meta.txt').read_text()
   tot+=len(s)
   for x in read(d/'checks.csv'):
    if x['mode'].endswith(('Shared','Tile')): assert int(x['changed'])==0,x
    qc.append(dict(run=name,**x))
   prior=-1
   for r in s:
    w=int(r['width']);g=int(r['grid']);m=r['mode'];a,b=float(r['start']),float(r['end'])
    assert b>a>0 and a>=prior-1e-7 and int(r['thermal'])<2
    prior=b
    k=(w,g,r['stage'])
    q=times.setdefault(k,{}).setdefault(m,dict(a=np.zeros((2,48)),slots=np.zeros((2,8),int),mem=(int(r['stackBytes']),int(r['scratchBytes']),int(r['lutBytes']))))
    j=names.index(name);i=int(r['round'])
    assert q['a'][j,i]==0 and q['mem']==(int(r['stackBytes']),int(r['scratchBytes']),int(r['lutBytes']))
    q['a'][j,i]=1000*(b-a)
    q['slots'][j,int(r['slot'])]+=1
  for (w,g,stage),cases in sorted(times.items()):
   assert len(cases)==8
   # Six complete order cycles in each run. Resample whole cycles and keep pairs together.
   indices=rng.integers(0,6,size=(3000,2,6))
   for m,q in cases.items():
    x=q['a']
    assert np.all(x>0) and np.all(q['slots']==6)
    st,tmp,lut=q['mem']
    summ.append(dict(group=group,output=w,grid=g,stage=stage,method=m,n=x.size,p50=np.median(x),p95=np.percentile(x,95),first=np.median(x[0]),reverse=np.median(x[1]),stackBytes=st,scratchBytes=tmp,lutPayloadBytes=lut))
   for ref,alt in [('seven12','six13'),('six13','four'),('six13','fourShared'),('four','fourShared'),('four','fourTile'),('six13','sixTile')]+([('seven12','seven13'),('six12invalid','six13')] if group=='factorial' else [('seven12','sevenShared'),('six13','sixShared'),('sixShared','fourShared'),('sevenShared','sixShared')]):
    a,b=cases[ref]['a'],cases[alt]['a'];diff=a-b
    boots=np.median(diff.reshape(2,6,8)[np.arange(2)[None,:,None],indices],axis=(1,2,3))
    rec=dict(group=group,output=w,grid=g,stage=stage,reference=ref,candidate=alt,medianA=np.median(a),medianB=np.median(b),savingPct=100*(1-np.median(b)/np.median(a)),pairedSavingMs=np.median(diff),low=np.percentile(boots,2.5),high=np.percentile(boots,97.5),wins=int(np.sum(diff>0)),count=diff.size)
    comp.append(rec)
    if group=='matched' and stage=='full' and ref=='sixShared': print(w,g,*(round(rec[k],4) for k in ['medianA','medianB','savingPct','pairedSavingMs','low','high','wins']))
save('timing_summary.csv',summ);save('contrasts.csv',comp);save('checks.csv',qc)
print(tot,'timed GPU commands.',len(qc),'frame comparisons. Peak change',max(int(q['max']) for q in qc))
