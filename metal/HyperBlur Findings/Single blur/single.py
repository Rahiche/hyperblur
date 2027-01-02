from statistics import median
import csv,sys,math
rows=list(csv.DictReader(open(sys.argv[1] if len(sys.argv)>1 else "iphone.csv")))
assert len(rows)==4800
for design in ['continuous','alternating']:
 for count in ['24','100']:
  paired=[]
  for method in ['HyperBlur','Apple MPS']:
   group=[r for r in rows if r['bubbles']==count and r['design']==design and r['method']==method and r['warmup']=='false']
   blocks=sorted(set(int(x['block']) for x in group))
   times=sorted(float(r['gpu_ms']) for r in group)
   assert min(times)>0
   blockmedians=[]
   intervals=elapsed=0
   for block in blocks:
    sub=[r for r in group if int(r['block'])==block]
    blockmedians.append(round(median(float(r['gpu_ms']) for r in sub),4))
    t=[float(r['presented_s']) for r in sub if float(r['presented_s'])>0]
    intervals+=len(t)-1
    elapsed+=t[-1]-t[0]
   print(design, count,method,len(times),'median, p95, worst',*[round(v,5) for v in [median(times),times[math.ceil(.95*len(times))-1],times[-1]]], 'blocks',blockmedians,'fps',round(intervals/elapsed,3) if design=='continuous' else 'mixed')
   paired.append((median(times),sorted(int(r['source_step']) for r in group),blockmedians))
  a,b=paired
  assert a[1]==b[1]
  print('saved %',round(100*(1-a[0]/b[0]),2),[round(100*(1-v/w),1) for v,w in zip(a[2],b[2])])
