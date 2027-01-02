"""Summarize all matched four-pose blocks from the fork benchmark."""
from statistics import median
from math import ceil
from collections import defaultdict
from pathlib import Path
import csv,sys
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path("lab/build/weave")
sys.path.insert(0,'lab/benchmarks/weave')
import live_report
out=csv.writer(sys.stdout)
out.writerow(['width','trial','method','edge_px','blocks','GPU_ms','GPU_p95_ms','from_build_to_GPU_end_ms','raster_ms','GPU_minus_sdk_paired_ms','SDK_wins'])
for w in (1920,3840):
 all_runs={};edges={}
 for p in sorted(root.glob('trial-'+str(w)+'-*')):
  d=live_report.load(p); counts,rejected=live_report.metal(d)
  assert d['width']==w and d['widths']['sdk']==d['widths']['engine']==d['widths']['stable']==d['widths']['enginePaint']
  assert len(rejected)<=d['samples']*len(d['rows'])/len(d['methods'])*.1/4
  for r in d['rows']:
   m=r['method'];edges[m]=d['widths'][m]
   for g,gpu,end,raster in zip(r['groups'],r['gpu'],r['ready'],r['raster'],strict=True):
    all_runs.setdefault((d['seed'],g),defaultdict(list))[m].append((gpu/1000,end/1000,raster/1000))
 for trial in sorted({k[0] for k in all_runs})+['all']:
  use=[r for (seed,g),r in all_runs.items() if trial=='all' or seed==trial]
  for m in edges:
   assert all(len(blk[m])==4 for blk in use)
   gpu,end,raster=zip(*(row for blk in use for row in blk[m]))
   match=[median(x[0] for x in blk[m])-median(x[0] for x in blk['sdk']) for blk in use]
   out.writerow([w,trial,m,edges[m],len(match),*[round(x,4) for x in (median(gpu),sorted(gpu)[ceil(.95*len(gpu))-1],median(end),median(raster),median(match))], sum(x>0 for x in match)])
d=live_report.load(root/'motion')
for m in d['methods']:
 rows=[x for x in d['rows'] if x['method']==m]
 assert len(rows)==128
 print('Tracked and fixed peak',m,max(max(x['maxStep']) for x in rows),max(max(x['fixedStep']) for x in rows),file=sys.stderr)
