import os
for key in ['OPENBLAS_NUM_THREADS','VIPS_CONCURRENCY','OMP_NUM_THREADS','VECLIB_MAXIMUM_THREADS','MAGICK_THREAD_LIMIT']:os.environ[key]='1'
os.environ['OPENCV_OPENCL_RUNTIME']='disabled'
os.environ["MAGICK_OCL_DEVICE"]="OFF"
import numpy as np, time, ctypes as C, json, statistics as st, math, sys
from pathlib import Path
V,I,D,S=C.c_void_p,C.c_int,C.c_double,C.c_char_p
def bind(lib,name,restype,*args):
 f=getattr(lib,name);f.argtypes=args;f.restype=restype;return f
lib=C.CDLL('./bench.dylib')
create=bind(lib,'create',V,I,I)
destroy=bind(lib,'destroy',None,V)
hb=bind(lib,'hb',None,V,V,V,I)
vi=bind(lib,'vi',None,V,V,V)
gen=bind(lib,'gen',None,I,I,I,V)
ref=bind(lib,'ref',None,I,I,V,V)
def sample(n):return sorted(set(range(0,n,31))|{n-1})
def init(w,h,quality=False):
 ims=[np.empty((h,w,4),np.uint8) for _ in range(4)]
 for i,x in enumerate(ims):gen(w,h,i,x.ctypes.data)
 if quality:
  for i,x in enumerate(ims):
   r=np.empty((len(sample(h)),len(sample(w)),4),np.float32)
   ref(w,h,x.ctypes.data,r.ctypes.data); np.save(f'ref-{w}-{i}',r)
 return ims
def step(w,h):
 x=np.zeros((h,w,4),np.uint8); x[:,w//2:]=255; x[:,:,3]=255;return x
def edge(arr):
 a=arr[arr.shape[0]//2,:,0].astype(float)
 def crossing(t):
  i=np.argmax(a>=t);return i-1+(t-a[i-1])/(a[i]-a[i-1])
 return round(float(crossing(229.5)-crossing(25.5)),3)
def metric(out,i):
 h,w,_=out.shape
 y,x=sample(h),sample(w)
 d=out[np.ix_(y,x)][:,:,:3].astype(float)-np.load(f'ref-{w}-{i}.npy')[:,:,:3]
 def psnr(a):return round(float(10*np.log10(255**2/(a*a).mean())),4)
 mask=(np.minimum(np.array(y),h-1-np.array(y))[:,None]>=256)&(np.minimum(np.array(x),w-1-np.array(x))[None,:]>=256)
 return [psnr(d),psnr(d[mask]),round(float(abs(d).max()),3)]
