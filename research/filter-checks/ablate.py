"""Run with python3 ablate.py /path/to/HyperBlur/native/cpu in a new output directory.
Python 3.10+, numpy, clang++ on macOS or Linux. Writes ablation.csv and summary.csv here.
No changes to library files. Runs the checked-in-code equivalent as well as private variants.
"""
from pathlib import Path
import sys, platform, hashlib, tempfile, ctypes as ct, subprocess, csv
import numpy as np
root=Path(sys.argv[1]).resolve()
src=root/'src'
code=(src/'precision.cpp').read_text()
print('precision.cpp',hashlib.sha256(code.encode()).hexdigest(),np.__version__,platform.machine())
alphas=[0.,.125,.20,.25,.30,.375,.5]
widths=[16.,17.5,31.75,32.,48.,64.,96.]
h,w=193,255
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
def refmat(n,s):
 r=int(np.ceil(5*s));u=np.arange(-r,r+1);g=np.exp(-.5*(u/s)**2);g/=g.sum()
 return np.array([np.bincount(np.clip(i+u,0,n-1),weights=g,minlength=n) for i in range(n)])
def ref(s):
 a,b=refmat(h,s),refmat(w,s)
 return {k:np.moveaxis(a @ np.moveaxis(v[:,:,:3],2,0) @ b.T,0,2) for k,v in scenes.items()}
refs={s:ref(s) for s in widths}
mask=(x==0)|(x==w-1)|(y==0)|(y==h-1)
V,I,D=ct.c_void_p,ct.c_int,ct.c_double
def build(d,a,repair):
 t=code
 if a!=.25:
  assert code.count('.25 * d * d')==1
  t=t.replace('.25 * d * d',str(a)+' * d * d')
 if not repair:
  assert t.count('< .001)')==1
  t=t.replace('< .001)','< 0.)')
 path=d/('variant'+str(a)+'_'+str(repair))
 cpp=str(path)+'.cpp'
 Path(cpp).write_text(t)
 so=str(path)+'.so'
 subprocess.run(['clang++','-std=c++17','-O3','-ffp-contract=off','-shared','-fPIC','-I'+str(root/'include'),'-I'+str(src),cpp,*[str(src/f) for f in ['area.cpp','area_simd.cpp','hyperblur.cpp']],'-o',so],check=True)
 lib=ct.CDLL(so,mode=ct.RTLD_LOCAL)
 lib.hyperblur_plan_create_ex.argtypes=[I,I,D,I,ct.POINTER(V)]
 lib.hyperblur_apply.argtypes=[V,V,ct.c_size_t,V,ct.c_size_t]
 lib.hyperblur_plan_destroy.argtypes=[V];lib.hyperblur_plan_destroy.restype=None
 lib.hyperblur_plan_backend.argtypes=[V];lib.hyperblur_plan_backend.restype=ct.c_char_p
 return lib
fields=['coefficient','refine','sigma','scene','backend','channels','beyond_half','on_boundary','max_abs','ambiguous_reference']
with tempfile.TemporaryDirectory() as d,open('ablation.csv','w') as f,open('summary.csv','w') as g:
 out=csv.writer(f);out.writerow(fields)
 wr=csv.writer(g);wr.writerow([fields[i] for i in [0,1,4,5,6,7,8,9]])
 for a,repair in [(a,1) for a in alphas]+[(.25,0)]:
  lib=build(Path(d),a,repair);total=cnt=bcnt=amb=0;mx=0
  for s in widths:
   plan=V();assert lib.hyperblur_plan_create_ex(w,h,s,3,ct.byref(plan))==0
   backend=lib.hyperblur_plan_backend(plan).decode()
   for k,v in scenes.items():
    dst=np.empty_like(v)
    assert lib.hyperblur_apply(plan,v.ctypes.data,4*w,dst.ctypes.data,4*w)==0
    assert (dst[:,:,3]==255).all()
    ideal=refs[s][k]
    error=np.abs(dst[:,:,:3]-ideal);bad=error>.5+1e-9
    ties=(np.abs(ideal-np.floor(ideal)-.5)<=1e-9).sum()
    stats=[error.size,bad.sum(),bad[mask].sum(),error.max(),ties]
    out.writerow([a,repair,s,k,backend,*stats])
    total+=error.size;cnt+=bad.sum();bcnt+=bad[mask].sum();mx=max(mx,error.max());amb+=ties
   lib.hyperblur_plan_destroy(plan)
  wr.writerow([a,repair,backend,total,cnt,bcnt,mx,amb])
  print(a,repair,backend,total,cnt,bcnt,float(mx),amb,flush=True)
