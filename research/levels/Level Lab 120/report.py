"""Pool the timestamps within the named follow-ups. Never bridge a change of block."""
from pathlib import Path
import json,csv,sys,math
from analyze import process,combined,read,save
assert __debug__
pad='--ipad' in sys.argv
root=Path('Pad' if pad else 'Results')
options=json.loads(Path('ipad.json' if pad else 'sessions.json').read_text())
records={}
for name in options['order']:
 d=root/name
 rows=process(d)
 t=json.loads((d/'trace.json').read_text())
 assert (t['meta'][0]=='iPad13,8') if pad else (t['meta'][0]=='iPhone17,1' and 'A18 Pro' in t['meta'][1])
 for e in t['blocks']:
  u=e['stats']
  assert u['cap']==120
  assert u['width'] in (3840,1920) and u['levels']==19-u['bits']
  if not pad: assert u['dw']==2032 and u['dh']==1143
  else: assert u['dw']==options['dw'] and u['dh']==options['dh']
  assert all(g>0 for g in e['dt'])
  assert len(e['target'])>2 and len(e['presentation'])==len(e['target'])
  assert all(abs(v-x+y)<1e-5 for v,x,y in zip(e['dt'],[p*1000 for p in e['presentation'][1:]],[p*1000 for p in e['presentation']]))
  # Keep exact timestamps in trace.json, shorten the copy sent to the chart.
  for col in ('target','presentation','gpu'):del e[col]
  e['dt']=[round(v,4) for v in e['dt']]
 records[name]=t
totals=[]
for bit in [12,13]:
 sub=[]
 for name in options['include']:
  for b in json.loads((root/name/'trace.json').read_text())['blocks']:
   s=b['stats']
   if (s['width'],s['grid'],s['bits'])==(options['width'],options['grid'],bit):
    sub.append(dict(dt=b['dt'],gpu=b['gpu'],skips=s['backpressure'],empty=s['empty']))
 assert sub
 totals.append(dict(bits=bit,levels=19-bit,width=options['width'],grid=options['grid'],blocks=len(sub),**combined(sub)))
save(root/'pooled.csv',totals)
print('POOLED');print(totals)
obj=dict(opts=options,total=totals,runs=records)
html=Path('report.in').read_text().replace('__DATA__',json.dumps(obj,separators=(',',':')))
if pad:
 html=html.replace('Results/','Pad/').replace('Replay.', 'iPadReplay.').replace('iPhone 16 Pro &nbsp;·&nbsp; A18 Pro &nbsp;·&nbsp; iOS 18.3.2','iPad Pro 12.9″ &nbsp;·&nbsp; M1 &nbsp;·&nbsp; iPadOS 17.5.1').replace('iPhone project','Xcode project').replace('the phone','the iPad').replace('The phone','The iPad').replace('__SWITCH__','<a href="Motion.html">View iPhone experiment ↗</a>')
else:
 html=html.replace('__SWITCH__','<a href="iPad.html">View iPad experiment ↗</a>').replace('<a class="sub" href="Replay.mp4">Open MP4</a>', '<a class="sub" href="Replay.mp4">Open MP4</a> <a class="sub" href="Start.mp4">Both at 120</a>')
Path('iPad.html' if pad else 'Motion.html').write_text(html)
