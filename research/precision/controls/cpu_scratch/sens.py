import csv,numpy as np,random,pathlib
methods='precise plain skip default spline vyv deriche fft32 ij tight schmid'.split()
sigs=[16.,31.75,48.,64.,96.]
for h in ['intel','amd','arm']:
 files=sorted(pathlib.Path('Evidence/results',h).glob('run*.csv'))
 assert len(files)==4
 first=[];second=[];indices=range(801,901)
 records=[]
 for j,f in enumerate(files):
  rows=list(csv.DictReader(open(f)))
  assert all((int(r['photo'])-801)%4==j for r in rows)
  for i in range(801+j,901,4):
   rng=random.Random(170921+i)
   S=sigs.copy();rng.shuffle(S)
   assert [float(r['sigma']) for r in rows if int(r['photo'])==i and r['method']=='ij']==S
  records+=rows
 data={(int(r['photo']),float(r['sigma']),r['method']):[float(r['t'+str(k)+'_us'])/1000 for k in (1,2,3)] for r in records}
 ij=np.asarray([[data[i,s,'ij'] for s in sigs] for i in indices])
 p=np.asarray([[data[i,s,'precise'] for s in sigs] for i in indices])
 rat=np.median(ij,axis=2)/np.median(p,axis=2)
 print(h,'ratio at first, second, third medians',np.round(np.median(ij/p,axis=0).T,4))
 print('median ratio first 20, last 20, excl first 20',np.median(rat[:20],axis=0),np.median(rat[-20:],axis=0),np.median(rat[20:],axis=0))
 print('minimum IJ all repetitions over worst Precise time same case',(ij.min(axis=2)/p.max(axis=2)).min())
 for name,t in [('ij',ij),('p',p)]:
  print(name,'per-photo p95',np.percentile(np.median(t,axis=2),95,axis=0),'individual p95',np.percentile(t,95,axis=(0,2)), 'worst', t.max(axis=(0,2)))
 excepts=[(i,s) for i in indices for s in sigs if np.median(data[i,s,'spline'])<np.median(data[i,s,'precise'])]
 print('spline faster',excepts)
