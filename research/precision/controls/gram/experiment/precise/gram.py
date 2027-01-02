"""Test the nearest least-squares and peak-preserving competitors to Precise.
Run via linux.sh on a dedicated Debian CPU. Uses the original image I/O, unrounded
FP64 target and error metrics. All timed kernels use the identical native inner loops."""
import os,sys
for k in ('OMP_NUM_THREADS','OPENBLAS_NUM_THREADS','VECLIB_MAXIMUM_THREADS','MKL_NUM_THREADS'):os.environ[k]='1'
from pathlib import Path
import subprocess,zipfile,hashlib,random,csv,ctypes as C
from time import perf_counter_ns
from compare_stencil import weights
from test import W,H,quality,reference,sigmas,photo
import numpy as np
methods={'plain':'0','quarter':'0.25','integrated':'0.236782839687907','gram':'gram','peak':'peak'}
root=Path(__file__).resolve().parent
src=root.parent/'common/cpu/src'
def prepare():
 work=root/'build';work.mkdir(exist_ok=True)
 opts=['clang++','-O3','-std=c++17','-ffp-contract=off','-fPIC','-fvisibility=hidden','-I'+str(src),'-I'+str(src.parent/'include'),'-DHYPERBLUR_SHARED','-DHYPERBLUR_BUILD']
 subprocess.run(opts+['-c']+[str(src/k) for k in ('area.cpp','area_simd.cpp','hyperblur.cpp')],cwd=work,check=True)
 t=(src/'precision.cpp').read_text()
 for k,z in methods.items():
  if k in ('gram','peak'):
   lut=['if (sigma == '+repr(s)+') { static const double w[][8] = {'+','.join('{'+','.join(float(y).hex() for y in row)+'}' for row in weights(int(s/4),s,z))+'};return Weights(w[phase],w[phase]+8);}' for s in sigmas]
   body='\n'.join(lut)+'\n__builtin_trap();'
   a=t.index('    Weights w;',t.index('Weights interpolator('));b=t.index('\n}',a)
   code=t[:a]+body+t[b:]
  elif k=='quarter':code=t
  else:code=t.replace('exp(.25 * d * d)','exp('+z+' * d * d)')
  assert (k=='quarter')==(code==t)
  (work/(k+'.cpp')).write_text(code)
  subprocess.run(opts+['-shared',k+'.cpp','area.o','area_simd.o','hyperblur.o','-o',k+'.so'],cwd=work,check=True)
def work(cpu,worker,n):
 os.sched_setaffinity(0,{cpu})
 P,I,D=C.c_void_p,C.c_int,C.c_double
 calls={};plans={};outs={};libs={}
 for k in methods:
  h=libs[k]=C.CDLL(str(root/'build'/(k+'.so')),mode=C.RTLD_LOCAL)
  h.hyperblur_plan_create_ex.argtypes=[I,I,D,I,C.POINTER(P)]
  h.hyperblur_apply.argtypes=[P,P,C.c_size_t,P,C.c_size_t];calls[k]=h.hyperblur_apply
  h.hyperblur_plan_destroy.argtypes=[P];h.hyperblur_plan_destroy.restype=None
  h.hyperblur_plan_backend.argtypes=[P];h.hyperblur_plan_backend.restype=C.c_char_p
  for s in sigmas:
   p=P();assert h.hyperblur_plan_create_ex(W,H,s,3,C.byref(p))==0;plans[k,s]=p
  outs[k]=np.empty((H,W,4),dtype='u1')
  print(k,h.hyperblur_plan_backend(p),flush=True)
 def call(k,s,a):
  f=calls[k];p=plans[k,s];u=a.ctypes.data;v=outs[k].ctypes.data
  t=perf_counter_ns();err=f(p,u,W*4,v,W*4);elapsed=perf_counter_ns()-t
  assert not err
  return round(elapsed/1000,1)
 a=np.random.default_rng(2455).integers(0,256,(H,W,4),dtype='u1')
 for _ in range(3):
  for s in sigmas:
   for k in methods:call(k,s,a)
 with open('output/run%d.csv'%worker,'w') as f,zipfile.ZipFile('validation.zip') as z:
  wr=csv.writer(f);wr.writerow('photo,sigma,method,t1_us,t2_us,t3_us,t4_us,t5_us,psnr,p99,edge,peak,miss,edge_miss,in_hash,out_hash,oracle_gap,worker'.split(','))
  for i in range(801+worker,901,n):
   a=photo(z,i);rng=random.Random(123897+i);ss=list(sigmas);rng.shuffle(ss)
   for s in ss:
    clock={k:[] for k in methods};order=list(methods);hs={}
    for j in range(5):
     rng.shuffle(order)
     for k in order:
      clock[k].append(call(k,s,a))
      d=hashlib.sha256(outs[k][:,:,:3].tobytes()).hexdigest()[:16]
      if j:assert hs[k]==d
      else:hs[k]=d
    ref,gap=reference(a,s)
    for k in methods:
     wr.writerow([i,s,k,*clock[k],*quality(outs[k][:,:,:3],ref),hashlib.sha256(a).hexdigest()[:16],hs[k],gap,worker])
   f.flush();print('completed',i,flush=True)
 for (k,s),p in plans.items():libs[k].hyperblur_plan_destroy(p)
if __name__=='__main__':
 if sys.argv[1]=='build':prepare()
 else:work(*map(int,sys.argv[1:]))
