from pathlib import Path
import os,csv,math,ctypes as c, hashlib,zipfile,io
os.environ["VECLIB_MAXIMUM_THREADS"]="1"
import numpy as np
from PIL import Image
w,h=1152,800
d=Path('Evidence/precise/deps')
raw={(int(r['photo']),float(r['sigma']),r['method']):r for f in Path('Evidence/results/intel').glob('run*.csv') for r in csv.DictReader(open(f))}
z=zipfile.ZipFile(Path('validation.zip'))
def mat(n,s):
 r=math.ceil(5*s)
 kernel=[math.exp(-.5*(i/s)**2) for i in range(-r,r+1)]
 a=np.array(kernel,np.float64)/math.fsum(kernel)
 i=np.arange(n)
 dist=i[None,:]-i[:,None]
 t=a[np.clip(r+dist,0,2*r)]
 t[abs(dist)>r]=0
 tails=np.pad(a[:r+1].cumsum()[::-1],(0,max(0,n-r-1)))[:n]
 t[:,0]=tails
 t[:,-1]=tails[::-1]
 assert np.max(abs(t.sum(axis=1)-1))<1e-14
 return t
P,I,D,U=c.c_void_p,c.c_int,c.c_double,c.c_size_t
sigmas=[16.,31.75,48.,64.,96.]
methods='precise plain skip star small pack'.split()
plans={}
mats={}
for k in methods:
 lib=c.CDLL(str((d/(k+'.so')).resolve()))
 lib.hyperblur_plan_create_ex.argtypes=(I,I,D,I,c.POINTER(P))
 lib.hyperblur_apply.argtypes=(P,P,U,P,U)
 for s in sigmas:
  plan=P()
  assert lib.hyperblur_plan_create_ex(w,h,s,3,c.byref(plan))==0
  plans[k,s]=lib,plan
  if s not in mats:mats[s]=mat(w,s),mat(h,s)
outf=open("cases.csv","w")
out=csv.writer(outf)
out.writerow("id sigma method nmiss edge near peak hash mismatch_vs_quarter".split())
for idx in range(801,901):
 a=Image.open(io.BytesIO(z.read("DIV2K_valid_HR/%04d.png"%idx))).convert("RGBA")
 if a.width<a.height:a=a.transpose(Image.Transpose.ROTATE_90)
 x,y=(a.width-w)//2,(a.height-h)//2
 src=np.ascontiguousarray(a.crop((x,y,x+w,y+h)))
 inp=hashlib.sha256(src).hexdigest()[:16]
 v=src[:,:,:3].transpose((2,0,1)).astype(np.float64,order="C")
 for s in sigmas:
  X,Y=mats[s]
  ideal=(Y@(v@X.T)).transpose(1,2,0)
  near=np.sum(abs(ideal-np.floor(ideal)-.5)<=1e-9)
  for k in methods:
   dst=np.empty_like(src)
   lib,p=plans[k,s]
   assert lib.hyperblur_apply(p,src.ctypes.data,w*4,dst.ctypes.data,w*4)==0
   assert np.min(dst[:,:,3])==255
   if k=='precise':base=dst
   cmp=dst[:,:,:3]
   dig=hashlib.sha256(cmp.tobytes()).hexdigest()[:16]
   e=abs(ideal-cmp)
   bad=e>.500000001
   n=int(bad.sum())
   edge=n-int(bad[1:-1,1:-1,:].sum())
   if k in ['precise','plain','skip']:
    r=raw[idx,s,k]
    assert (dig,inp,n,edge)==(r['out_hash'],r['in_hash'],int(r['miss']),int(r['edge_miss'])),(idx,s,k,dig,r)
   out.writerow([idx,s,k,n,edge,near,np.max(e),dig,np.sum(dst!=base)])
 outf.flush()
 if idx%5==0:print(idx,flush=True)
