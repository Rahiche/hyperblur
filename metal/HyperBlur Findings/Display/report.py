"""Build the self-contained local display report. Input files remain alongside it."""
from pathlib import Path
import json,csv,statistics,sys
from collections import defaultdict
sys.dont_write_bytecode=True
from summarize import summarize
data={}
for p in sorted(Path('.').glob('*.csv')):
 if p.stem.endswith('-summary'):continue
 phases=defaultdict(list)
 for row in csv.DictReader(p.open()):
  phases[int(row['segment'])].append(row)
 for k,rows in phases.items():
  r=rows[0]
  d=data.setdefault(p.stem,{'hz':int(r['requested_fps']),'drawable':r['width']+' × '+r['height'],'cases':{}})
  bucket=d['cases'].setdefault(int(r['levels']),{})
  bucket.setdefault(r['filter'],[]).append(rows)
for name,d in data.items():
 for load,case in d['cases'].items():
  assert set(case)=={'HyperBlur','MPS'}
  for m,blocks in case.items():
   s=summarize(blocks)
   s['segments']=[summarize([b])['fps'] for b in blocks]
   s['intervalTimes']=[]
   for b in blocks:
    ts=sorted(set(float(x['presented_s']) for x in b if float(x['presented_s'] or '0')>0))
    s['intervalTimes'].append([round(1000*(t-u),3) for u,t in zip(ts,ts[1:])])
   case[m]=s
Path('../Display.html').write_text(Path('report.template').read_text().replace('MEASURED_JSON',json.dumps(data,separators=(',',':'))))
print([(n,d['hz'],list(d['cases'])) for n,d in data.items()])
