from PIL import Image
import numpy as np,json
from pathlib import Path
p=Path('build/weave/tent-window-q')
s=json.load(open(p/'data.json'))
print(s['pass']['captured'],s['pass']['scaled'],s['pass']['variants'])
for k in ['edge','orbit','tide','drift']:
 for m in ['','-tent','-enginePaint']:
  a,b=(np.array(Image.open(d/(k+m+'.png')))[::17,::17,:3].astype(float) for d in [p,p.parent/'tent-q'])
  print(k+m,np.round(a.mean(axis=(0,1)),2),np.round(abs(a-b).mean(),2),abs(a-b).max(),a[35,36,:3])
