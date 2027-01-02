"""Independent post-review tests. Run from this directory with the main Evidence directory as argument."""
from pathlib import Path
import csv,hashlib,sys
import numpy as np
F=Path(__file__).resolve().parent
E=Path(sys.argv[1]).resolve()
def load(path):
 d={}
 for f in sorted(path.glob('run*.csv')):
  with f.open() as fp:
   for r in csv.DictReader(fp):
    k=int(r['photo']),float(r['sigma']),r['method']
    assert k not in d
    d[k]=r
 return d
orig=load(E/'results/amd')
assert len(orig)==5500
assert __debug__
xrange=range(801,901)
ss=[16,31.75,48,64,96]
rng=np.random.default_rng(4328511)
indices=rng.integers(0,100,size=(10000,100))
def ci(x,stat):
 return np.percentile(stat(x[indices],axis=1),[2.5,97.5])
def compare(run,out):
 d=load(F/run/'cloud-amd/output')
 assert d,run
 for ln in (F/run/'cloud-amd/output/host.txt').read_text().splitlines():
  if len(ln.split('  ')[0])!=64:continue
  digest,path=ln.split('  ')
  if '/build/' in path:continue
  assert digest==hashlib.sha256((F/run/'experiment'/path).read_bytes()).hexdigest()
 methods=['quarter','plain','gram','peak','integrated'] if run=='gram' else ['quarter','plain','plain10','plain12','fft0','fft128']
 assert len(d)==500*len(methods)
 for (i,s,m),r in d.items():
  assert r['in_hash']==orig[i,s,'precise']['in_hash']
  if m in ('quarter','plain','fft0'):
   old=orig[i,s,{'quarter':'precise','plain':'plain','fft0':'fft32'}[m]]
   assert r['out_hash']==old['out_hash'] and int(r['miss'])==int(old['miss']),(i,s,m,r['miss'],old['miss'])
 def col(m,v):
  return np.array([[float(d[i,s,m][v]) if d[i,s,m][v] else np.nan for s in ss] for i in xrange])
 def timings(m):
  return np.median(np.array([col(m,'t%d_us'%i) for i in range(1,6)]),axis=0)
 base=timings('quarter')
 for k in methods:
  err=col(k,'miss');delta=err-col('quarter','miss');T=timings(k)
  times=['']*3
  if np.isfinite(T).all():
   assert np.min(T)>0
   a=np.median(T/base,axis=1);times=[np.median(a),*ci(a,np.median)]
  dd=delta.sum(1)
  line=[run,k,int(err.sum()),int(col(k,'edge_miss').sum()),col(k,'peak').max(),int((delta<0).sum()),int((delta>0).sum()),dd.mean(),*ci(dd,np.mean),*times,*err.sum(0).astype(int)]
  out.writerow(line);print(*line[:13])
with (F/'comparisons.csv').open('w') as f:
 out=csv.writer(f);out.writerow('trial,method,miss,edge_miss,peak,fewer_than_quarter,more_than_quarter,mean_extra_per_photo,extra_ci_low,extra_ci_high,ratio_to_quarter,time_ci_low,time_ci_high,miss_16,miss_31.75,miss_48,miss_64,miss_96'.split(','))
 for k in ['gram','stress']:compare(k,out)
