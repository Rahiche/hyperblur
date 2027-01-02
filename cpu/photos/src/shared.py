import os
for k in ('OPENBLAS_NUM_THREADS','OMP_NUM_THREADS','MKL_NUM_THREADS','NUMEXPR_NUM_THREADS'):
 os.environ[k]='1'
os.environ['OPENCV_OPENCL_RUNTIME']='disabled'
from pathlib import Path
import numpy as np, cv2 as cv,ctypes as ct,json,random,hashlib,statistics as st,csv,time,sys,math
cv.ocl.setUseOpenCL(False);cv.setNumThreads(0)
assert cv.getNumThreads()==1 and not cv.ocl.useOpenCL()
W,H=1344,864
sigmas=(16,32,48,64,96)
V,I,F=ct.c_void_p,ct.c_int,ct.c_float
def bind(lib,name,res,*args):
 f=getattr(lib,name);f.argtypes=args;f.restype=res;return f
def status(*msg):
 s=' '.join(map(str,msg));print(s,flush=True)
 if os.environ.get('HB_REPORT'):
  with open('/dev/ttyS0','w') as f:print('PHOTO-INFO',s,file=f)
def write(file,rows):
 with open(file,'w') as f:
  t=csv.DictWriter(f,fieldnames=rows[0]);t.writeheader();t.writerows(rows)
def read(file):
 with open(file) as f:return list(csv.DictReader(f))
def coord(n,i):return np.unique(np.r_[0,np.arange(i%7,n,7),n-1]).astype(np.int32)
def xy(i):return coord(W,i),coord(H,i//7)
def enc(a,q):
 ok,d=cv.imencode('.jpg',a,[cv.IMWRITE_JPEG_QUALITY,q]);assert ok;return d
def sha(x):return hashlib.sha256(x).hexdigest()
