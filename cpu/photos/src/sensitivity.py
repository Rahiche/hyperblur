"""Describe sensitivity to tighter per-photo limits. Main inference uses the full paired sets."""
from shared import *
from view import grouping
rows=[]
for stage in ('test','solo','balanced'):
 data=grouping(stage)
 for p in read(stage+'_pairs.csv'):
  s=int(p['target'])
  g=data[p['mode'],s]
  a,b=g[p['a']],g[p['b']]
  assert [r['i'] for r in a]==[r['i'] for r in b]
  d={k:np.abs(np.array([float(r[k]) for r in a])-np.array([float(r[k]) for r in b])) for k in ('psnr','p99','edge_rmse')}
  ratios=np.array([float(y['ms'])/float(x['ms']) for x,y in zip(a,b)])
  for tol in (.25,.5,1.0):
   ok=(d['psnr']<=tol)&(d['p99']<=.25)&(d['edge_rmse']<=.25)
   rows.append(dict(stage=stage,mode=p['mode'],target=s,a=p['a'],b=p['b'],db_tolerance=tol,all_images=len(a),
      psnr_within=int((d['psnr']<=tol).sum()),all_three_within=int(ok.sum()),fraction=round(float(ok.mean()),5),
      full_speed=p['speed'],subset_speed=round(float(np.median(ratios[ok])),5) if ok.sum()>=30 else ''))
write('sensitivity.csv',rows)
