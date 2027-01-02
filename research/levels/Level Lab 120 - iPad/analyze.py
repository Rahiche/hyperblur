"""Use positive Metal presentation timestamps, grouped within each measured block."""
import csv,sys,json,statistics as s
from collections import defaultdict
from pathlib import Path
assert __debug__
def read(path):
 with open(path) as h: return list(csv.DictReader(h))
def save(name,data):
 with open(name,'w',newline='') as h:
  w=csv.DictWriter(h,fieldnames=list(data[0]));w.writeheader();w.writerows(data)
def pct(v,p):
 x=sorted(v);k=p*(len(x)-1);i=int(k)
 return x[i]+(k-i)*(x[min(i+1,len(x)-1)]-x[i])
def combined(blocks):
 intervals=sum([b['dt'] for b in blocks],[])
 g=sum([b['gpu'] for b in blocks],[])
 secs=sum(intervals)/1000
 fps=len(intervals)/secs
 slow=sum(t>1000*1.25/120 for t in intervals)
 return dict(fps=fps,intervals=len(intervals),seconds=secs,long=slow,longPct=100*slow/len(intervals),gap95=pct(intervals,.95),gap99=pct(intervals,.99),maxGap=max(intervals),gpu50=s.median(g),gpu95=pct(g,.95),gpuMax=max(g),empty=sum(b['empty'] for b in blocks),backpressure=sum(b['skips'] for b in blocks),estimatedShortfall=max(0,round(120*secs)-len(intervals)))
def process(root):
 folder=Path(root)
 info=(folder/'device.txt').read_text().splitlines()
 print(folder.name,info[0:2],info[-1])
 assert 'errors=0' in info[-1]
 cfg=read(folder/'blocks.csv')
 data=read(folder/'frames.csv');rows=defaultdict(list)
 for r in data: rows[int(r['block'])].append(r)
 assert len(rows)==len(cfg)
 blocks=[];summary=[];per=[];groups=defaultdict(list)
 for j,b in enumerate(cfg):
  assert int(b['block'])==j
  xs=rows[j]
  skips=int(b['backpressure'])+int(b['noDrawable'])
  assert int(b['callbacks'])==len(xs)+skips
  r=xs[0]
  for k in ['bits','levels','gridW','gridH','width','height','drawableW','drawableH','screenHz','stackBytes']:
   assert all(q[k]==r[k] for q in xs)
  assert r['gridW']==b['grid'] and r['levels']==b['levels'] and r['bits']==b['bits']
  bits=int(r['bits'])
  a=[x for x in xs if float(x['presented'])>0]
  stamps=[float(x['presented']) for x in a]
  dt=[1000*(y-x) for x,y in zip(stamps,stamps[1:])]
  assert dt and min(dt)>0,(j,min(dt))
  gpu=[1000*(float(x['gpuEnd'])-float(x['gpuStart'])) for x in xs]
  assert min(gpu)>0
  rel=[float(x['elapsed']) for x in a]
  assert all(x<y for x,y in zip(rel,rel[1:]))
  key=(int(b['output']),int(b['grid']),bits,int(r['levels']))
  t=dict(block=j,width=key[0],grid=key[1],bits=bits,levels=key[3],cap=int(r['screenHz']),dw=int(r['drawableW']),dh=int(r['drawableH']),bytes=int(r['stackBytes']),thermal=max(int(x['thermal']) for x in xs),sent=len(xs))
  raw=dict(dt=dt,gpu=gpu,empty=len(xs)-len(stamps),skips=skips)
  rec=dict(**t,**combined([raw]));per.append(rec)
  blocks.append(dict(stats=rec,dt=dt,gpu=gpu,target=rel,presentation=[v-stamps[0] for v in stamps]))
  groups[key].append(raw)
 for (w,n,b,l),seq in sorted(groups.items()):
  out=dict(width=w,grid=n,bits=b,levels=l,blocks=len(seq),**combined(seq))
  summary.append(out)
  print(('%d/%4d  %2d-%d   %6.2f fps   %4d/%4d long   p95/max %5.2f/%5.2f    GPU %5.2f  %5.2f    unshown %d')%(w,n,b,l,out['fps'],out['long'],out['intervals'],out['gap95'],out['maxGap'],out['gpu50'],out['gpu95'],out['empty']))
 save(folder/'perBlock.csv',per);save(folder/'summary.csv',summary)
 (folder/'trace.json').write_text(json.dumps(dict(meta=info,summary=summary,blocks=blocks),separators=(',',':')))
 return summary
if __name__=='__main__':
 for folder in sys.argv[1:] or sorted(Path('Results').iterdir()):
  if Path(folder).is_dir():process(folder)
