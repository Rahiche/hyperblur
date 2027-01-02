"""Independent FP64 dense reference and compute-only hash checks, one Apple M3."""
from pathlib import Path
import os,sys
base=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(base/'precise'))
from test import *
def dense(n,s):
 rad=math.ceil(5*s)
 weights=[math.exp(-k*k/(2*s*s)) for k in range(-rad,rad+1)]
 sw=math.fsum(weights)
 G=np.zeros((n,n),np.float64)
 for i in range(n):
  a=max(i-rad,0);b=min(i+rad,n-1)
  G[i,a:b+1]=weights[rad-i+a:rad-i+b+1]
  G[i,0]=math.fsum(weights[:rad-i+1]) if i<=rad else 0
  G[i,n-1]=math.fsum(weights[rad-i+n-1:])
 return G/sw
init(W,H)
ms=['precise','plain','skip']
z=zipfile.ZipFile(sys.argv[1])
orig={(int(r['photo']),float(r['sigma']),r['method']):r for f in sorted((base/'results/intel').glob('run*.csv')) for r in csv.DictReader(open(f)) if r['method'] in ms}
K={s:(plans(W,H,s,ms),dense(H,s),dense(W,s)) for s in sigmas}
with open(base/'results/dense.csv','w') as f:
 wr=csv.writer(f);wr.writerow('photo,sigma,method,miss,perimeter,peak,cloud_miss,hash_equal,near_ties'.split(','))
 for i in range(801,901):
  src=photo(z,i);inp=prepare(src);rgba=src[:,:,:3].transpose(2,0,1).astype('d',order='C')
  for s,(k,Y,X) in K.items():
   # Vertical pass first. No Fourier transform, sampled convolutions or approximated taps.
   val=((Y@rgba)@X.T).transpose(1,2,0)
   nt=int(np.count_nonzero(np.abs(val-np.floor(val)-.5)<=1e-9))
   for n in ms:
    _,out=call(inp,k,s,n)
    e=np.abs(out-val);bad=e>.500000001
    r=orig[i,s,n]
    assert hashlib.sha256(src).hexdigest()[:16]==r['in_hash']
    wr.writerow([i,s,n,bad.sum(),bad.sum()-bad[1:-1,1:-1].sum(),e.max(),r['miss'],int(hashlib.sha256(out.tobytes()).hexdigest()[:16]==r['out_hash']),nt])
  f.flush()
  if i%10==0:print(i,flush=True)
for k,*r in K.values():close(k)
