"""Check balanced, paired results for the mobile precision experiment. Standard library."""
import csv,statistics as st,collections
from pathlib import Path
assert __debug__
base=Path(__file__).resolve().parent
cases=['six32','four32','six16','four16','sixCentered','fourCentered','sixSampler','fourSampler']
values=collections.defaultdict(list);qc=collections.defaultdict(list);size={}
def read(p):
 with p.open() as f:return list(csv.DictReader(f))
def save(p,rows):
 with (base/p).open('w',newline='') as h:
  d=csv.DictWriter(h,fieldnames=list(rows[0]));d.writeheader();d.writerows(rows)
total=checks=0
for run,width,grids in [('A',1920,(480,1040,1360)),('B',1920,(1360,1040,480)),('C',3840,(480,1040)),('D',3840,(1040,480))]:
 root=base/'Results'/('half'+run)
 assert (root/'done.txt').read_text()=='complete'
 assert 'Apple M1 GPU' in (root/'meta.txt').read_text()
 ts=read(root/'timings.csv')
 assert len(ts)==len(grids)*2*32*8
 total+=len(ts);last=-1
 rev=run in 'BD'
 for idx,x in enumerate(ts):
  a=float(x['start']);b=float(x['end']);mode=x['mode'];g=int(x['grid']);stage=x['stage']
  assert a>=last-1e-7 and b>a and int(x['thermal'])<2
  last=b
  slot=idx%8;r=idx//8%32;pos=7-slot if rev else slot
  assert g==grids[idx//512] and width==int(x['width']) and int(x['slot'])==slot and int(x['round'])==r
  assert stage==('full' if (idx//256%2)^rev else 'build')
  assert cases[(r+(-pos//2 if pos%2==0 else (pos+1)//2))%8]==mode
  key=(width,g,stage,mode)
  mem=int(x['stackBytes'])+int(x['scratchBytes'])
  assert mem==size.setdefault(key,mem)
  values[key].append(1000*(b-a))
 rows=read(root/'checks.csv');assert len(rows)==2*len(grids)*6
 checks+=len(rows)
 for row in rows:
  assert row['reference']==cases[cases.index(row['mode'])%2]
  assert int(row['count'])==3*width*width*9//16
  qc[width,int(row['grid']),row['mode']].append(row)
out=[];contrasts=[]
for (w,g,stage,m),a in sorted(values.items()):
 assert len(a)==64
 rows=qc.get((w,g,m),[])
 assert len(rows)==(0 if m.endswith('32') else 4)
 peak=max((int(q['max']) for q in rows),default=0)
 err=sum(int(q['total']) for q in rows)/max(1,sum(int(q['count']) for q in rows))
 out.append(dict(width=w,grid=g,stage=stage,mode=m,ms=st.median(a),p95=st.quantiles(a,n=100,method='inclusive')[94],first=st.median(a[:32]),reverse=st.median(a[32:]),buffersMiB=size[w,g,stage,m]/2**20,peak=peak,meanAbs=err))
 if not m.startswith('six'):continue
 b=values[w,g,stage,m.replace('six','four')]
 dif=[u-v for u,v in zip(a,b)]
 contrasts.append(dict(width=w,grid=g,stage=stage,format=m[3:],six_ms=st.median(a),four_ms=st.median(b),reduction=100*(1-st.median(b)/st.median(a)),paired=st.median(dif),wins=sum(t>0 for t in dif),n=len(a)))
print(total,'timed',checks,'comparisons',max(int(q['max']) for rows in qc.values() for q in rows),'peak')
for r in contrasts:
 if r['stage']=='full': print(*(round(x,4) if isinstance(x,float) else x for x in r.values()))
for m in cases[2:]:
 rows=[r for (w,g,i),q in qc.items() if i==m for r in q]
 print(m,'peak',max(int(q['max']) for q in rows),'total errors per RGB sample',sum(int(q['total']) for q in rows)/sum(int(q['count']) for q in rows))
save('storage.csv',out);save('storage_pairs.csv',contrasts)
