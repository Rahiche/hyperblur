"""Recompute timing, allocation and image comparisons. Python 3.10+ and NumPy.
Use from the adjacent folder. No cloud access, accounts or project IDs required.
"""
import csv, json,sys
from pathlib import Path
import numpy as np
assert __debug__
def read(f):
 with f.open() as fp:return list(csv.DictReader(fp))
root=Path('Results')
runs=sys.argv[1:] or ['forward','reverse']
out=[]
cases={}
observations={}
probes={}
charts={}
device={}
weights={}
for name in runs:
 d=root/name
 device[name]=(d/'device.txt').read_text().strip().splitlines()
 probes[name]=read(d/'probe.csv')
 assert len(probes[name])==8
 for row in probes[name]:
  if row['storage']=='32':
   assert abs(float(row['error'])-float(row['idealError']))<0.0004
   assert (float(row['error'])>2)==(row['bits']=='12' and row['levels']=='6')
 mem=read(d/'memory.csv')
 assert len(mem)==6
 times=read(d/'timing.csv')
 assert len(times)==6*96*5
 t0=0
 for r in times:
  t=float(r['start']);end=float(r['end']);n=int(r['batch'])
  assert end>t>=t0> -1 and abs((end-t)*1000/n-float(r['ms']))<1e-8
  t0=end
 for line in mem:
  case=line['case']
  w,s,p=map(int,case.split('-'))
  cols={k:int(v) for k,v in line.items() if k!='case'}
  assert cols['w']==(w+s-1)//s and cols['h']==(w*9//16+s-1)//s
  assert cols['bank7']>cols['bank6'] and cols['bank6']>=6*cols['w']*cols['h']*p//2
  if case in cases:assert cols==cases[case]
  cases[case]=cols
  q=(d/('quality-'+case+'.csv')).read_text().strip().split(',')
  assert q[0]==case and int(q[2])==w*w*9//16
  observations[name,case]=list(map(float,q[1:]))
  for stage in ('build','frame'):
   data=[r for r in times if r['case']==case and r['stage']==stage]
   options=['12/7','13/6']+(['13/7'] if stage=='frame' else [])
   matrix=np.zeros((len(options),96))
   for j in range(96):
    rr=[r for r in data if int(r['pair'])==j]
    assert len(rr)==len(options)
    assert sorted(int(r['slot']) for r in rr)==list(range(len(options)))
    for r in rr:
     i=options.index(r['bits']+'/'+r['levels'])
     assert matrix[i,j]==0
     matrix[i,j]=float(r['ms'])
     assert int(r['batch'])==(1 if stage=='frame' else (24 if s==32 else 1 if s==4 else (3 if w==3840 else 6)))
   assert np.all(matrix>0)
   weights[name,case,stage]=matrix
def summary(name,x):
 # Block resampling of 12 consecutive matched poses keeps complete assignment cycles.
 rng=np.random.default_rng(780123)
 n=x.shape[1];a,b=x[:2]
 ix=rng.integers(0,8,size=(4000,n//96,8))
 ix+=np.arange(n//96)[None,:,None]*8
 ix=(ix.reshape(4000,-1,1)*12+np.arange(12)).reshape(4000,-1)
 A,B=np.median(a),np.median(b)
 boot=100*(1-np.median(b[ix],axis=1)/np.median(a[ix],axis=1))
 lo,hi=np.percentile(boot,[2.5,97.5])
 d=dict(run=name,case=case,stage=stage,pairs=n,ms7=A,ms6=B,save_ms=A-B,save_pct=(1-B/A)*100,
        p95_7=np.percentile(a,95),p95_6=np.percentile(b,95),paired_delta_ms=np.median(a-b),
        ci_low=lo,ci_high=hi,win_fraction=np.mean(b<a),
        control13_7_ms=np.median(x[2]) if len(x)>2 else None)
 out.append(d)
 return d
for case,mem in cases.items():
 charts[case]={'mem':mem,'quality':[observations[name,case] for name in runs]}
 for stage in ('build','frame'):
  seq=[]
  for name in runs:
   m=weights[name,case,stage]
   seq.append(summary(name,m))
  z=summary('pooled',np.concatenate([weights[name,case,stage] for name in runs],axis=1))
  charts[case][stage]=seq+[z]
  print('%s %-6s %.5f -> %.5f ms  %+.2f%% saved [%.2f, %.2f]   runs'%(case,stage,z['ms7'],z['ms6'],z['save_pct'],z['ci_low'],z['ci_high']),*[round(r['save_pct'],2) for r in seq])
with (root/'Summary.csv').open('w') as fp:
 w=csv.DictWriter(fp,list(out[0]));w.writeheader();w.writerows(out)
(root/'report.json').write_text(json.dumps(dict(cases=charts,device=device,runs=runs,patch=probes),indent=1))
