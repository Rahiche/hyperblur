"""Single-threaded trials. See protocol.md. Start outside any initialized JVM."""
import os
for env in ('OMP_NUM_THREADS','OPENBLAS_NUM_THREADS','VECLIB_MAXIMUM_THREADS','MKL_NUM_THREADS','BLIS_NUM_THREADS'):os.environ[env]='1'
import ctypes as C, sys, time, csv, pathlib,zipfile,io,hashlib,random,math,platform
from pathlib import Path
import numpy as np
import scipy,scipy.fft as fft
from PIL import Image
import jpype as jp
root=Path(__file__).resolve().parent/'deps'
P,I,F,D=C.c_void_p,C.c_int,C.c_float,C.c_double
clock=time.perf_counter_ns
W,H=1152,800
sigmas=[16.,31.75,48.,64.,96.]
names='precise plain skip default spline vyv deriche fft32 ij tight schmid'.split()
def init(w,h):
 global lib,other,java
 if not jp.isJVMStarted():
  if platform.system()=='Darwin':
   from subprocess import check_output
   jvm=check_output(['/usr/libexec/java_home'],text=True).strip()+'/lib/server/libjvm.dylib'
  else:jvm=jp.getDefaultJVMPath()
  jp.startJVM(jvm,'-Djava.awt.headless=true','-XX:ActiveProcessorCount=1','-XX:+UseSerialGC','-Xbatch','-Xms96m','-Xmx384m',classpath=[str(root/'ij.jar'),str(root)])
 java=jp.JClass('Trial')(w,h)
 lib={}
 for name in ['precise','skip','plain']:
  m=C.CDLL(str(root/(name+'.so')),mode=C.RTLD_LOCAL)
  m.hyperblur_plan_create_ex.argtypes=[I,I,D,I,C.POINTER(P)]
  m.hyperblur_plan_backend.argtypes=[P];m.hyperblur_plan_backend.restype=C.c_char_p
  m.hyperblur_plan_destroy.argtypes=[P];m.hyperblur_plan_destroy.restype=None
  m.hyperblur_apply.argtypes=[P,P,C.c_size_t,P,C.c_size_t]
  lib[name]=m
 other=C.CDLL(str(root/'methods.so'))
 other.make.argtypes=[I,I,D];other.make.restype=P
 other.release_plan.argtypes=[P];other.release_plan.restype=None
 other.run.argtypes=[P,P,P];other.run.restype=None
 other.recurse.argtypes=[P,I,I,F,I];other.recurse.restype=None
def gaussian(s):
 r=math.ceil(5*s);p=np.arange(-r,r+1);g=np.exp(-.5*(p/s)**2);return g/g.sum()
def plans(w,h,s,methods=names):
 k={}
 for n in methods:
  if n in lib or n=='default':
   d=lib.get(n,lib['precise']);p=P()
   assert d.hyperblur_plan_create_ex(w,h,s,0 if n=='default' else 3,C.byref(p))==0
   k[n]=d,p
  if n=='spline':k[n]=other.make(w,h,s)
  if n=='fft32':
   g=gaussian(s);k[n]=[]
   for a in [w,h]:
    l=fft.next_fast_len(a+len(g)-1,real=True)
    pad=np.zeros(l,np.float32);pad[:len(g)]=g
    k[n].append((l,fft.rfft(np.roll(pad,-(len(g)//2))),len(g)//2))
 return k
def close(k):
 for n,v in k.items():
  if n=='spline':other.release_plan(v)
  elif n!='fft32':v[0].hyperblur_plan_destroy(v[1])
def prepare(src):
 return (src,jp.JArray(jp.JInt)(src.view(np.int32).reshape(-1)),np.ascontiguousarray(src[:,:,:3].transpose(2,0,1),np.float32))
def call(inputs,k,s,n):
 src,inp,planar=inputs;h,w=src.shape[:2]
 if n in ('ij','tight','schmid'):
  t=java.run(inp,s,{'ij':0,'tight':1,'schmid':2}[n])
  return t,np.asarray(java.output(),dtype=np.int32).view(np.uint8).reshape((h,w,4))[:,:,:3].copy()
 if n in ('vyv','deriche'):
  a=planar.copy();addr=a.ctypes.data
  t=clock();other.recurse(addr,w,h,s,int(n=='deriche'));t=clock()-t
  return t,np.clip(np.floor(a.transpose(1,2,0)+.5),0,255).astype(np.uint8)
 if n=='fft32':
  t=clock();data=planar
  for l,sp,r in k[n]:
   z=data.shape[2];v=np.pad(data,((0,0),(0,0),(r,l-z-r)),mode='edge')
   data=fft.irfft(fft.rfft(v,axis=-1)*sp,n=l,axis=-1)[:,:,r:r+z].transpose(0,2,1)
  t=clock()-t
  return t,np.clip(np.floor(data.transpose(1,2,0)+.5),0,255).astype(np.uint8)
 out=np.empty_like(src);a,b=src.ctypes.data,out.ctypes.data
 if n=='spline':
  p=k[n];t=clock();other.run(p,a,b);t=clock()-t
 else:
  d,p=k[n];t=clock();ok=d.hyperblur_apply(p,a,w*4,b,w*4);t=clock()-t
  assert not ok
 return t,out[:,:,:3].copy()
def reference(src,s):
 from scipy.signal import fftconvolve
 g=gaussian(s);r=len(g)//2
 a=src[:,:,:3].astype(float)
 for axis in [1,0]:
  pads=[(0,0)]*3;pads[axis]=(r,r)
  a=fftconvolve(np.pad(a,pads,mode='edge'),g.reshape((1,-1,1) if axis else (-1,1,1)),axes=(axis,),mode='valid')
 # Independent direct evaluation including corners and one interior point.
 h,w=a.shape[:2];largest=0.
 for y,x in [(0,0),(h-1,w-1),(53,107),(h//2,w//2)]:
  ys=np.bincount(np.clip(np.arange(y-r,y+r+1),0,h-1),weights=g,minlength=h)
  xs=np.bincount(np.clip(np.arange(x-r,x+r+1),0,w-1),weights=g,minlength=w)
  value=ys@src[:,:,1].astype(float)@xs
  largest=max(largest,abs(value-a[y,x,1]))
 assert largest<1e-8,largest
 return a,largest
def quality(a,ref):
 er=np.abs(a-ref);sq=np.square(er)
 edge=(sq[[0,-1],:,:].sum()+sq[1:-1,[0,-1],:].sum())/(3*(2*len(a)+2*a.shape[1]-4))
 mx=er.max();miss=(er>.500000001);count=int(miss.sum());edgecount=int(count-miss[1:-1,1:-1].sum())
 edb=10*np.log10(255**2/sq.mean())
 f=er.reshape(-1);k=math.ceil(.99*f.size)-1;f.partition(k)
 return [float(edb),float(f[k]),math.sqrt(edge),float(mx),count,edgecount]
def photo(z,i):
 b=z.read('DIV2K_valid_HR/%04d.png'%i)
 pic=Image.open(io.BytesIO(b)).convert('RGB')
 if pic.width<pic.height:pic=pic.transpose(Image.Transpose.ROTATE_90)
 x=(pic.width-W)//2;y=(pic.height-H)//2;assert min(x,y)>=0
 a=np.empty((H,W,4),np.uint8);a[:,:,:3]=np.asarray(pic.crop((x,y,x+W,y+H)));a[:,:,3]=255
 return a
def work(path,rows,out,cpu=-1):
 if cpu>=0:os.sched_setaffinity(0,{cpu})
 init(W,H);out=Path(out);out.mkdir(exist_ok=True)
 z=zipfile.ZipFile(path)
 seed=np.random.default_rng(12943).integers(0,256,(H,W,4),dtype=np.uint8);seed[:,:,3]=255
 seed=prepare(seed);k=plans(W,H,48.)
 print('backend',lib['precise'].hyperblur_plan_backend(k['precise'][1]),'CPU',cpu,flush=True)
 for n in names:
  for j in range(8 if n in ['ij','tight','schmid'] else 3):call(seed,k,48.,n)
 close(k)
 with open(out/('run%d.csv'%cpu),'w') as f:
  wr=csv.writer(f)
  wr.writerow('photo,sigma,method,t1_us,t2_us,t3_us,psnr,p99,edge,peak,miss,edge_miss,in_hash,out_hash,oracle_gap,worker'.split(','))
  for i in rows:
   a=photo(z,i);inp=prepare(a);ha=hashlib.sha256(a).hexdigest()[:16];rng=random.Random(170921+i)
   ss=sigmas.copy();rng.shuffle(ss)
   for s in ss:
    k=plans(W,H,s);times={m:[] for m in names};order=names.copy();answers={}
    for j in range(3):
     rng.shuffle(order)
     for m in order:
      t,aout=call(inp,k,s,m);times[m].append(round(t/1e3,1))
      if j==0:answers[m]=aout
      else:assert np.array_equal(answers[m],aout),m
    close(k)
    ref,gap=reference(a,s)
    for m in names:
     row=quality(answers[m],ref)
     wr.writerow([i,s,m,*times[m],*[format(x,'.15g') for x in row],ha,hashlib.sha256(answers[m].tobytes()).hexdigest()[:16],format(gap,'.3g'),cpu])
    f.flush()
   print('completed',i,flush=True)
if __name__=='__main__':
 path,folder,first,last,cpu,skip=sys.argv[1:]
 work(path,range(int(first),int(last)+1,int(skip)),folder,int(cpu))
