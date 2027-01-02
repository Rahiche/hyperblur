"""Recompute the measurements directly from the stored evaluation rows."""
from pathlib import Path
import gzip,csv,statistics,sys
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[3]/'benchmarks/results/cpu-precision'
def read(name):
 values={}
 for r in csv.DictReader(gzip.open(root/name,'rt')):
  k=(int(r['sigma']),int(r['i']),r['name'])
  assert k not in values
  values[k]=r
 return values
raw=read('test.csv.gz')
full=read('full.csv.gz')
assert len(full)==4500
med=statistics.median
rows=[]
bad=0
peak=0
for sigma in (16,32,48,64,96):
 times={n:[] for n in ('precise','imagej','imagej-tight','hb','next')}
 ratios=[];wins=0
 checks=[0,0]
 for i in range(30,330):
  for name,ts in times.items():
   x=raw[sigma,i,name]
   ms=med(float(x[k]) for k in ('t0','t1','t2'))
   assert abs(ms-float(x['ms']))<.00002
   ts.append(ms)
  ratios.append(times['imagej'][-1]/times['precise'][-1])
  wins+=ratios[-1]>1
  p=full[sigma,i,'precise']
  peak=max(peak,float(p['max']))
  bad+=int(p['nonnearest'])
  for j,other in enumerate(['imagej','imagej-tight']):
   q=full[sigma,i,other]
   checks[j]+=float(p['psnr'])>=float(q['psnr']) and all(float(p[key])<=float(q[key]) for key in ['max','p99','edge_rmse'])
 assert min(checks)==300
 rows.append([sigma,*[round(med(ts),4) for ts in times.values()],round(med(ratios),4), wins,*checks])
print('Peak byte error',peak,'non-nearest values',bad,'out of',1344*864*3*1500,file=sys.stderr)
w=csv.writer(sys.stdout)
w.writerow(['sigma','precise_ms','imagej_ms','imagej_tight_ms','hb_ms','next_ms','paired_ratio','faster_than_imagej','passes_standard','passes_tight'])
w.writerows(rows)
