"""Check the provenance of both knot sets, the GPU probe and captured pixels. Build offline viewer."""
from pathlib import Path
import numpy as np
from PIL import Image
import re,json,base64
assert __debug__
root=Path('Results')
r=json.loads((root/'report.json').read_text())
assert r['runs']==['forward','reverse']
def load(fname):return json.loads((Path('tests')/fname).read_text())
six=load("threshold.json")['8191']['knots']
seven=[sum(2*i*i*a for i,a in enumerate(p))<<33 for p in load('r9-c4.json')['log7']]
src=Path('Source/App/Levels.swift').read_text().replace('_','')
for label,values in [('six',six),('seven',seven)]:
 block=src.split('let '+label+': [Int64] = [')[1].split(']')[0]
 assert list(map(int,re.findall('[0-9]+',block)))==values
def kernel(v):
 i=np.arange(-9,10)
 a,b=.5,1.
 for _ in range(62):
  x=(a+b)/2
  q=x**(i*i)
  p=q/(4*np.bincount(i%4,q)[i%4])
  if (p*i*i).sum()<v:a=x
  else:b=x
 assert abs((p*i*i).sum()-v)<1e-12
 return np.outer(p,p)
v=60.50942**2/1024-0.25
def blend(pos,bit):
 t=np.array(pos,dtype=float)/2**57
 k=t.searchsorted(v)-1
 m=2**bit-1
 g=round((v-t[k])/(t[k+1]-t[k])*m)
 x=kernel(t[k])*(1-g/m)+kernel(t[k+1])*(g/m)
 return x,k,g
mask=(blend(six,12)[0]>kernel(v))
def response(z):return z[mask].sum()*255
target=response(kernel(v))
photos={}
for i,run in enumerate(r['runs']):
 d=root/run
 assert r['device'][run][0]=='iPhone17,1' and 'A18 Pro' in r['device'][run][1]
 assert r['device'][run][3]==('reverse=false' if i==0 else 'reverse=true')
 for test in r['patch'][run]:
  x,k,g=blend(six if test['levels']=='6' else seven,int(test['bits']))
  assert int(test['step'])==g and int(test['leftIndex'])==k
  assert abs(target-float(test['targetCode']))<1e-9
  assert abs(abs(response(x)-target)-float(test['idealError']))<1e-9
 names=[d/'seven.png',d/'six.png']
 data=[np.asarray(Image.open(n).convert('RGB')) for n in names]
 assert data[0].shape==data[1].shape==(2160,3840,3)
 delta=np.abs(data[0].astype(np.int16)-data[1])
 counts=[np.count_nonzero(delta.any(axis=2)),3840*2160,delta.max(),delta.mean(),np.sqrt((delta.astype(float)**2).mean())]
 key=['3840-32-32','3840-8-32'][i]
 assert np.allclose(counts,r['cases'][key]['quality'][i],rtol=1e-12)
 print(run,counts)
 photos[run]=['data:image/png;base64,'+base64.b64encode(n.read_bytes()).decode() for n in names]
html=Path('report.html.in').read_text()
html=html.replace('__DATA__',json.dumps(r)).replace('__MASK__',json.dumps(mask.astype(int).ravel().tolist())).replace('__PHOTOS__',json.dumps(photos))
Path('iPhone results.html').write_text(html)
print('Knot, step, reference, capture checks passed')
