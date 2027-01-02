from common import *
from PIL import Image,ImageFilter
import cv2 as cv, pyvips as v, random
cv.ocl.setUseOpenCL(False)
v.cache_set_max(0)
vlib=C.CDLL(str(next(Path('v/lib').glob('python*/site-packages/pyvips_binary.dylibs/libvips*.dylib'))))
vc=bind(vlib,'vips_concurrency_get',I)
assert vc()==1 and not cv.ocl.useOpenCL() and v.cache_get_max()==0
def functions(w,h,xs):
 p=create(w,h)
 d=np.empty_like(xs[0]);d.fill(0)
 ins=[a.ctypes.data for a in xs];out=d.ctypes.data
 pils=[Image.fromarray(a) for a in xs]
 vs=[v.Image.new_from_memory(a.data,w,h,4,'uchar') for a in xs]
 def HB(i,md):
  hb(p,ins[i],out,md);return d
 def VI(i):
  vi(p,ins[i],out);return d
 def vp(i,**args):
  return vs[i].gaussblur(64,**args).write_to_memory()
 def fit(n,mode):
  l=round(w/n);k=round(h/n)
  a=np.zeros((k,l,4),np.uint8);b=np.empty_like(a)
  var=.25 if mode==cv.INTER_AREA else 1/6
  sx=math.sqrt((64*l/w)**2-var);sy=math.sqrt((64*k/h)**2-var)
  def f(i):
   cv.resize(xs[i],(l,k),dst=a,interpolation=mode)
   cv.GaussianBlur(a,(0,0),sx,dst=b,sigmaY=sy,borderType=cv.BORDER_REPLICATE)
   return cv.resize(b,(w,h),dst=d,interpolation=cv.INTER_LINEAR)
  return f
 fns={'HB-sparse':lambda i:HB(i,0),'HB-dense':lambda i:HB(i,1),
  'vImage-3box':VI,'cv-stack295':lambda i:cv.stackBlur(xs[i],(295,295),dst=d),
  'Pillow':lambda i:pils[i].filter(ImageFilter.GaussianBlur(64)),
  'vips':lambda i:vp(i),'vips-01':lambda i:vp(i,min_ampl=.01),
  'vips-approx':lambda i:vp(i,min_ampl=.01,precision='approximate'),
  'cv-gauss':lambda i:cv.GaussianBlur(xs[i],(385,385),64,dst=d,borderType=cv.BORDER_REPLICATE)}
 for n in [8,16,24]:
  fns['cv-area'+str(n)]=fit(n,cv.INTER_AREA)
  fns['cv-linear'+str(n)]=fit(n,cv.INTER_LINEAR)
 return fns,p
def materialize(z,w,h):
 if isinstance(z,np.ndarray):return z
 if isinstance(z,Image.Image):return np.asarray(z)
 return np.frombuffer(z,np.uint8).reshape(h,w,4)
def run(w,group):
 h=w*9//16
 cv.setNumThreads(-1 if group=='multi' else 0)
 print('threads',cv.getNumThreads(),vc(),w,group,flush=True)
 xs=init(w,h,True)
 fns,p=functions(w,h,xs)
 # Separate, untimed step at two offsets
 a=step(1152,256);b=a.copy();b[:,:585,:3]=0
 fstep,ps=functions(1152,256,[a,b])
 fast=['HB-sparse','HB-dense','cv-linear8','cv-linear16','cv-linear24','cv-area8','cv-area16','cv-area24']
 med=['vImage-3box','cv-stack295','Pillow']
 slow=['cv-gauss','vips','vips-01','vips-approx']
 if group=='fast':names,wu,num=fast,8,32
 elif group=='medium':names,wu,num=med,3,12
 elif group=='slow':names,wu,num=slow,1,4
 elif group=='multi':names,wu,num=fast[2:]+['cv-stack295'],6,24
 else:raise ValueError()
 trials={k:dict(ms=[],cpu=[],quality=[],edge=[],checks=[]) for k in names}
 rng=random.Random(2841)
 for j in range(-wu,num):
  order=names.copy();rng.shuffle(order)
  i=j%4
  for k in order:
   f=fns[k];tc=time.process_time_ns();t=time.perf_counter_ns()
   z=f(i)
   dt=(time.perf_counter_ns()-t)/1e6;cpu=(time.process_time_ns()-tc)/1e6
   if j>=0:
    r=trials[k]
    r['ms'].append(dt);r['cpu'].append(cpu)
    vout=materialize(z,w,h)
    if j<4:r['quality'].append(metric(vout,i))
    # Force reads outside timer, check stable output for every rotated input
    check=int(vout[::143,::171,:3].sum())
    if j>=4:assert check==r['checks'][i]
    r['checks'].append(check)
    del vout
   del z
  if group=='slow':print('slow iteration',j,flush=True)
 for k,r in trials.items():
  r['edge']=[edge(materialize(fstep[k](i),1152,256)) for i in range(2)]
  print(w,k,round(st.median(r['ms']),4),round(st.median(r['cpu'])/st.median(r['ms']),2),r['edge'],round(st.mean(a[0] for a in r['quality']),2),flush=True)
  Path(f'core-{w}-{group}.json').write_text(json.dumps(trials,indent=1))
 destroy(p);destroy(ps)
if __name__=='__main__':
 print('Versions',cv.__version__,Image.__version__,v.__version__,[v.version(i) for i in range(3)],np.__version__,flush=True)
 for group in sys.argv[1:] or ['fast','medium','multi','slow']:
  for w in [3840,1920]:run(w,group)
