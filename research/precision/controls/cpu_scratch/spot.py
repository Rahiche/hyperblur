import sys
from pathlib import Path
sys.path.insert(0,str(Path('Evidence/precise').resolve()))
from test import *
z=zipfile.ZipFile(Path('validation.zip'))
raw={(int(r['photo']),float(r['sigma']),r['method']):r for f in Path('Evidence/results/arm').glob('run*.csv') for r in csv.DictReader(open(f))}
init(W,H)
for i,s in [(846,16.),(801,31.75),(850,48.),(875,64.),(900,96.)]:
 src=photo(z,i);inp=prepare(src)
 k=plans(W,H,s)
 ref,gap=reference(src,s)
 for m in names:
  _,y=call(inp,k,s,m)
  q=quality(y,ref)
  r=raw[i,s,m]
  hashed=hashlib.sha256(y.tobytes()).hexdigest()[:16]==r['out_hash']
  difs=np.array(q)-np.array([float(r[k]) for k in ('psnr','p99','edge','peak','miss','edge_miss')])
  print(i,s,m,hashed,max(abs(difs)),q[-2],r['miss'],flush=True)
 close(k)
