from pathlib import Path
import os,csv,math,ctypes as c, hashlib,zipfile,io
os.environ["VECLIB_MAXIMUM_THREADS"]="1"
import numpy as np
from PIL import Image
w,h=255,193
d=Path('Evidence/precise/deps')
old={(float(r['sigma']),r['scene'],float(r['coefficient']),int(r['refine'])):r for r in csv.DictReader(open('Evidence/precise/ablation.csv'))}
def mat(n,s):
 r=math.ceil(5*s)
 g=np.array([math.exp(-k*k/(2*s*s)) for k in range(-r,r+1)])
 g/=math.fsum(g)
 t=np.zeros((n,n))
 for j in range(n):
  for k,v in enumerate(g,j-r):
   t[j,min(n-1,max(0,k))]+=v
 return t
P,I,D,U=c.c_void_p,c.c_int,c.c_double,c.c_size_t
sigmas=[16.,17.5,31.75,32.,48.,64.,96.]
methods='precise plain skip star small pack exactpack'.split()
y,x=np.indices((h,w))
rng=np.random.default_rng(784109)
scenes={
'noise':rng.integers(0,256,size=(h,w,3),dtype=np.uint8),
'blocks':rng.integers(0,256,size=(7,9,3),dtype=np.uint8)[y//29,x//29],
'shapes':np.stack([x+y<239,(x-83)**2+(y-102)**2<63**2,(x//13+y//31)%2],axis=2)*255,
'edges':np.stack([x==0,y==h-1,((x+y)%5!=0)&((x==w-1)|(y==0))],axis=2)*255,
'ramps':np.stack([x,(255*y)//(h-1),(x*5+3*y)%256],axis=2),
'stripes':np.stack([x%2,y%2,(x//17+y//3)%2],axis=2)*255}
scenes={k:np.ascontiguousarray(np.dstack((v,np.full((h,w),255))),np.uint8) for k,v in scenes.items()}
matrices={s:(mat(w,s),mat(h,s)) for s in sigmas}
for k in methods:
 lib=c.CDLL(str((d/(k+'.so')).resolve()))
 lib.hyperblur_plan_create_ex.argtypes=(I,I,D,I,c.POINTER(P))
 lib.hyperblur_apply.argtypes=(P,P,U,P,U)
 N=0;E=0
 for s in sigmas:
  plan=P()
  assert lib.hyperblur_plan_create_ex(w,h,s,3,c.byref(plan))==0
  X,Y=matrices[s]
  for name,src in scenes.items():
   dst=np.empty_like(src)
   assert lib.hyperblur_apply(plan,src.ctypes.data,w*4,dst.ctypes.data,w*4)==0
   v=src[:,:,:3].transpose((2,0,1)).astype(np.float64,order="C")
   ideal=(Y@(v@X.T)).transpose(1,2,0)
   e=abs(ideal-dst[:,:,:3])
   bad=e>.500000001
   n=int(bad.sum())
   edge=n-int(bad[1:-1,1:-1,:].sum())
   if k in ['precise','plain','skip']:
    r=old[s,name,0 if k=='plain' else .25,0 if k=='skip' else 1]
    assert n==int(r['beyond_half']) and edge==int(r['on_boundary']) and abs(e.max()-float(r['max_abs']))<1e-10,(s,name,k,n,edge,r)
   N+=n;E+=edge
   if name=='stripes' and n: print(k,s,n,bad.sum(axis=(0,1)),edge, e.max())
 print(k,N,E)
