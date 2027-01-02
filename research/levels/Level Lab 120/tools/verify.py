"""Check aggregate results directly from frames.csv without importing the report code."""
from pathlib import Path
import csv,statistics,math,json,itertools
root=Path(__file__).resolve().parent.parent
def rows(p):
 with open(p) as f: return list(csv.DictReader(f))
for name,config in [('Results','sessions.json'),('Pad','ipad.json')]:
 d=root/name
 cfg=json.loads((root/config).read_text())
 for ref in rows(d/'pooled.csv'):
  bits=ref['bits']
  diffs=[];gpu=[];duration=0;count=0;blocks=0
  for n in cfg['include']:
   for block,frames in itertools.groupby(rows(d/n/'frames.csv'),lambda v:v['block']):
    x=list(frames);a=x[0]
    if int(a['width'])!=cfg['width'] or int(a['gridW'])!=cfg['grid'] or a['bits']!=bits: continue
    assert all(t['bits']==bits and int(t['levels'])==19-int(bits) and t['screenHz']=='120' for t in x)
    ts=[float(t['presented']) for t in x]
    assert min(ts)>0 and len(set(ts))==len(ts) and sorted(ts)==ts
    delta=[1000*(y-z) for z,y in zip(ts,ts[1:])]
    assert bool(max(delta)>1250/120)==(bits=='12')
    duration+=ts[-1]-ts[0];count+=len(x)-1;blocks+=1
    diffs+=delta
    gpu.extend((float(t['gpuEnd'])-float(t['gpuStart']))*1000 for t in x)
  assert blocks==int(ref['blocks']) and count==int(ref['intervals'])
  assert sum(t>1250/120 for t in diffs)==int(ref['long'])
  for k,v in [('fps',count/duration),('gap95',statistics.quantiles(diffs,n=100,method='inclusive')[94]),('gpu50',statistics.median(gpu)),('gpu95',statistics.quantiles(gpu,n=100,method='inclusive')[94])]:
   assert math.isclose(v,float(ref[k]),abs_tol=1e-7),(name,k,v,ref[k])
  print(name,bits,blocks,count,round(count/duration,3))
