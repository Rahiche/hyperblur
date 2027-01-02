import numpy as np
from PIL import Image
from scipy.ndimage import map_coordinates
import sys
dir = sys.argv[1] if len(sys.argv)>1 else 'pass-q'
for scene in ["tide","tokyo_neon","orbit"]:
 def read(n,d=dir):return np.asarray(Image.open('build/weave/'+d+'/'+scene+n+'.png'),float)
 t=read('')
 h,w=t.shape[:2]
 grid=np.pad(t,((32,32+(-h)%32),(32,32),(0,0)),mode="edge").reshape((h+31)//32+2,32,w//32+2,32,4).mean(axis=(1,3))
 y,x=np.mgrid[:grid.shape[0]-1,:grid.shape[1]-1]+.5
 a,b,c=.34996494,.13158214,.01845292
 def Q(i,j):
  dx,dy=[(.93508527,2.81358792,4.71321341)[q] for q in [i,j]]
  return sum(map_coordinates(grid[:,:,k], [y+v*dy,x+u*dx],order=1,mode='nearest') for u in (-1,1) for v in (-1,1))
 def channel(k):
  v=(a*a-c*(b+c))*Q(0,0)+a*b*(Q(0,1)+Q(1,0))+b*(b+c)*Q(1,1)+.5*c*(Q(0,2)+Q(2,0))
  return map_coordinates(v.round(),(np.mgrid[:h,:w]+.5)/32,order=1,mode='nearest').round()
 rgb=[]
 for k in range(3):rgb.append(channel(k))
 expected=np.stack(rgb,axis=-1)
 for name,d in [('-chip',dir),('-manyOnTile','arch-q')]:
  delta=read(name,d)[:,:,:3]-expected
  print(scene,name,abs(delta).max(),abs(delta).mean(),delta[117,-1])
