import csv, numpy as np, hashlib, pathlib, collections, statistics, random
D=pathlib.Path('Evidence')
reader=lambda f:list(csv.DictReader(open(f)))
R=D/'results'
means={(r['host'],r['method']):r for r in reader(R/'per-photo.csv')}
timing={(r['host'],r['method'],float(r['sigma'])):r for r in reader(R/'timing.csv')}
acc={(r['host'],r['method']):r for r in reader(R/'accuracy.csv')}
sigmas=[16.,31.75,48.,64.,96.]
methods='precise plain skip default spline vyv deriche fft32 ij tight schmid'.split()
hosts=['intel','amd','arm']
B=np.random.default_rng(20270101).integers(0,100,(5000,100))
A={}
for h in hosts:
 for line in (R/h/'host.txt').read_text().splitlines():
  if '  ' in line:
   z,f=line.split('  ',1)
   if len(z)==64 and 'deps/' not in f:assert hashlib.sha256((D/f).read_bytes()).hexdigest()==z
 rows=[r for f in sorted((R/h).glob('run*.csv')) for r in reader(f)]
 assert len(rows)==5500
 store={(int(r['photo']),float(r['sigma']),r['method']):r for r in rows}
 assert len(store)==5500
 print(h,'max oracle gap',max(float(r['oracle_gap']) for r in rows))
 keys=[(i,s) for i in range(801,901) for s in sigmas]
 get=lambda m,k:np.array([store[i,s,m][k] for i,s in keys]).reshape(100,5)
 T=lambda m:np.stack([get(m,f't{j}_us').astype(float)/1000 for j in [1,2,3]],axis=2)
 Q=lambda m:np.stack([get(m,k).astype(float) for k in ('psnr','p99','edge','peak')],axis=2)*np.array([1,-1,-1,-1])
 t0=np.median(T('precise'),axis=2)
 q0=Q('precise')
 m0=get('precise','miss').astype(int)
 crit=lambda v,f:np.percentile(f(v[B],axis=1),[2.5,97.5])
 chk=lambda n,k: np.testing.assert_allclose(float(k),n,rtol=0,atol=2e-10)
 for m in methods:
  Tm=T(m)
  assert (Tm>0).all()
  tm=np.median(Tm,axis=2)
  q=Q(m)
  misses=get(m,'miss').astype(int)
  edge=get(m,'edge_miss').astype(int)
  ratio=tm/t0
  med=np.median(ratio,axis=1)
  raw=means[h,m]
  for v,k in zip([np.median(med),*crit(med,np.median),np.mean((misses-m0).sum(axis=1)),*crit((misses-m0).sum(axis=1),np.mean)],'median_overall low high miss_delta_mean_per_crop delta_lower delta_upper'.split()):
   chk(v,raw[k])
  for l,s in enumerate(sigmas):
   for v,k in zip([np.median(tm[:,l]),np.percentile(tm[:,l],95),np.median(ratio[:,l]),*crit(ratio[:,l],np.median),sum(ratio[:,l]>1)],'median_ms p95_ms ratio_over_precise low high precise_faster'.split()):
    chk(v,timing[h,m,s][k])
  for v,k in zip([misses.sum(),edge.sum(),-q[:,:,3].min(),np.all(q0>=q,axis=2).sum(),(m0>misses).sum(),(m0<misses).sum()], 'miss edge_miss peak precise_wins_all_metrics fewer_misses_than_precise more_misses_than_precise'.split()):
   chk(v,acc[h,m][k])
  A[h,m]=get(m,'out_hash')
  if m in ('ij','plain','skip','tight','spline'):
   print(' ',m,'ratio',np.median(med), 'raw min ratio', (Tm/T('precise')).min(), 'per-case min ratio',ratio.min(), 'all metrics',np.all(q0>=q,axis=2).sum(), 'strict',np.all(q0>q,axis=2).sum(),'4way 1e-9',np.all(q0>=q-1e-9,axis=2).sum(),'4way 1e-6',np.all(q0>=q-1e-6,axis=2).sum(), 'time p95/med',np.percentile(Tm,95)/np.median(Tm))
   print('    worker med ratios and first/last 20 cases',np.median(med.reshape(25,4),axis=0), np.median(med[:20]),np.median(med[-20:]))
   if m=='ij':print('per-worker ratios', [list(np.round(np.median(ratio[i::4],axis=0),3)) for i in range(4)])
  if h=='intel' and m=='plain':
   print('  plain miss savings', (misses-m0).sum(axis=0),'count by sigma',[(m0<misses).sum(axis=0),(m0>misses).sum(axis=0)],'percent',100*(misses-m0).sum(axis=0)/misses.sum(axis=0))
   print('  cluster intervals',np.percentile((misses-m0).sum(axis=1)[B].sum(axis=1)/misses.sum(axis=1)[B].sum(axis=1),[2.5,97.5]))
   print('  delta/width', [crit(x,np.mean) for x in (misses-m0).T])
   print('  count photos improved',((misses-m0).sum(axis=1)>0).sum(), 'PSNR delta quantiles', np.percentile(q0[:,:,0]-q[:,:,0],[0,25,50,75,100]))
   print('  p99 equality',np.sum(q0[:,:,1]==q[:,:,1]), 'edge equality',np.sum(q0[:,:,2]==q[:,:,2]))
   bad=np.argwhere(~np.all(Q('skip')>=Q('tight'),axis=2))
   for i,j in bad: print('skip loses',i+801,sigmas[j],Q('skip')[i,j]-Q('tight')[i,j])
  if m=='precise':
   print('max per s',Tm.max(axis=(0,2)),'/ p95 per s',np.percentile(Tm,95,axis=(0,2)))
print('common',[(m,np.sum((A['intel',m]==A['amd',m])&(A['intel',m]==A['arm',m]))) for m in methods])
