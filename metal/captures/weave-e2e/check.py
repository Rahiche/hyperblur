from pathlib import Path
from PIL import Image
import numpy as np
for i,name in enumerate(('edge','orbit','tide','drift','alpine_golden','tokyo_neon'),start=2):
 path=Path.home()/f'Library/Containers/org.hyperblur.hbWeaveLive/Data/tmp/weave-check-{i}.raw'
 s=np.array(Image.open('build/weave/pass-check/'+name+'.png'),float)
 h,w=s.shape[:2]
 cells=np.pad(s,((32,32+(-h)%32),(32,32),(0,0)),mode='edge').reshape((h+31)//32+2,32,w//32+2,32,4).mean(axis=(1,3))
 t=np.fromfile(path,'<f2').astype(float).reshape(cells.shape)*255
 d=t-cells
 y,x,k=np.unravel_index(abs(d).argmax(),d.shape)
 print(name,'max',(y,x,k),np.max(abs(d)), 'center', np.max(abs(d[1:-1,1:-1])), 'max by channel',abs(d).max((0,1)))
 print('worst', t[y,x], cells[y,x], 'at right', d[4,-1], 'alpha',t[:,:,3].min())
