import csv,json,hashlib,statistics,math
from pathlib import Path
def read(file):
 with open(file) as f:return list(csv.DictReader(f))
r=json.loads(Path("ipad.json").read_text())
for item in read("Pad/pooled.csv"):
 bits=item['bits']; durations=0;count=busy=long=0;elapsed=[]
 for name in r["include"]:
  p=Path("Pad")/name
  rows=read(p/'frames.csv')
  for b in read(p/'blocks.csv'):
   if b['bits']!=bits or int(b['grid'])!=r['grid']:continue
   z=[x for x in rows if x['block']==b['block']]
   assert len(z)+int(b['backpressure'])==int(b['callbacks'])
   busy+=int(b['backpressure'])
   ts=[float(x['presented']) for x in z]
   assert all(t>0 for t in ts) and ts==sorted(set(ts))
   durations+=ts[-1]-ts[0];count+=len(ts)-1
   long+=sum(1 for a,c in zip(ts,ts[1:]) if c-a>1.25/120)
   elapsed.extend((float(x['gpuEnd'])-float(x['gpuStart']))*1000 for x in z)
 assert count==int(item['intervals']) and busy==int(item['backpressure']) and long==int(item['long'])
 assert math.isclose(statistics.median(elapsed),float(item['gpu50'])) and math.isclose(count/durations,float(item['fps']))
 print(bits,count,round(count/durations,4),busy,long)
for src in ['Research/Source/App','Live/Source/App','Research/FirstBuild']:
 assert Path(src,'Audit.swift').read_text().split('"""')[1].strip()==Path('Research/bank.csv').read_text().strip()
for name in ['gap1','gap2','gap3','gap4','gap5','pairA','pairB','pairC','installed']:
 parent=Path('Pad',name)
 assert 'errors=0' in (parent/'device.txt').read_text()
print('Table and timing checks passed')

assert __debug__
alltimed=0;allchecked=0;frames=0;parts=0
for run in sorted(Path('Research/Results').glob('*')):
 assert (run/'done.txt').read_text()=='complete'
 s=read(run/'timings.csv')
 alltimed+=len(s)
 assert all(float(x['end'])>float(x['start']) and int(x['thermal'])==0 for x in s)
 qc=read(run/'checks.csv')
 allchecked+=len(qc)
 assert all(int(x['max'])<=1 for x in qc)
for a in ['Pad','Live/Pad']:
 for path in sorted(Path(a).glob('*/frames.csv')):
  d=path.parent
  assert 'errors=0' in (d/'device.txt').read_text()
  z=read(path)
  frames+=len(z)
  blocks=read(d/'blocks.csv')
  parts+=len(blocks)
  for b in blocks:
   r=[x for x in z if x['block']==b['block']]
   assert all(x['gridW']==b['grid'] and x['levels']==b['levels'] and x['width']==b['output'] and x['bits']==b['bits'] for x in r)
   assert all(int(x['screenHz'])==120 for x in r)
   assert all(float(x['gpuEnd'])>float(x['gpuStart']) for x in r)
  if d.name in ('bigA','bigB','bigClip','sampled','sampledRev'):
   assert 'storage=Fast' in (d/'status.txt').read_text()
   assert 'policy=standard' in (d/'status.txt').read_text()
   assert all(int(x['width'])==3840 and int(x['height'])==2160 and int(x['drawableW'])==2732 for x in z)
  for q in read(d/'summary.csv'):
   seq=[x for x in z if x['bits']==q['bits'] and x['gridW']==q['grid'] and x['width']==q['width']]
   intervals=[]
   for k in set(x['block'] for x in seq):
    times=sorted(float(x['presented']) for x in seq if x['block']==k and float(x['presented'])>0)
    intervals.extend(t-s for s,t in zip(times,times[1:]) if t>s)
   assert math.isclose(len(intervals)/sum(intervals),float(q['fps']),rel_tol=1e-7),(d,q)
   assert sum(t>1.25/120 for t in intervals)==int(q['long'])
for f in ['Research/Half/App/Audit.swift','Archive/probeFields/Audit.swift']:
 assert Path(f).read_text().split('"""')[1].strip()==Path('Research/bank.csv').read_text().strip()
assert Path('Live/Source/App/Blur.metal').read_bytes()==Path('Research/Half/App/Blur.metal').read_bytes()
assert (alltimed,allchecked)==(39424,828)
print(alltimed,'GPU commands',allchecked,'comparisons',frames,'live rows',parts,'live blocks')
u=read('Pad/repeats.csv')
for i,row in enumerate(read('Pad/pooled.csv')):
 assert all(math.isclose(float(u[4+i][k]),float(row[k])) for k in ('fps','intervals','long','gpu50','gap95'))
for channel,fps,skips in [('4',117.13,84),('6',103.80,484)]:
 runs=[q for trial in ['bigA','bigB','bigClip'] for q in read(Path('Live/Pad',trial,'summary.csv')) if q['levels']==channel]
 assert len(runs)==3
 assert sum(int(x['long']) for x in runs)==skips
 assert round(sum(int(x['intervals']) for x in runs)/sum(float(x['seconds']) for x in runs),2)==fps
print('Buffered and eight-run pools confirmed.')
