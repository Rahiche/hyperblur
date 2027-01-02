from common import *
import cv2 as cv, random
cv.ocl.setUseOpenCL(False);cv.setNumThreads(0)
assert cv.getNumThreads()==1 and not cv.ocl.useOpenCL()
w,h=3840,2160
sources=[]
def encode(x,q):
 ok,data=cv.imencode('.jpg',x,[cv.IMWRITE_JPEG_QUALITY,q]);assert ok;return data
for name in ['tokyo_neon.jpg','alpine_golden.jpg']:
 img=cv.resize(cv.imread(name,cv.IMREAD_COLOR),(w,h),interpolation=cv.INTER_CUBIC)
 sources.append(encode(img,95))
print('4K q95 input bytes',[len(s) for s in sources],flush=True)
p=create(w,h)
xs=np.empty((h,w,4),np.uint8);dst=np.empty_like(xs)
bgr=np.empty((h,w,3),np.uint8)
refs=[]
for src in sources:
 rgb=cv.imdecode(src,cv.IMREAD_COLOR);cv.cvtColor(rgb,cv.COLOR_BGR2BGRA,dst=xs)
 r=np.empty((len(sample(h)),len(sample(w)),4),np.float32)
 ref(w,h,xs.ctypes.data,r.ctypes.data);refs.append(r[:,:,:3])
def psnr(y,i):
 a=cv.imdecode(y,cv.IMREAD_COLOR); assert a.shape==(h,w,3)
 diff=a[np.ix_(sample(h),sample(w))].astype(float)-refs[i]
 return float(10*np.log10(255**2/np.mean(diff*diff)))
def do(which,j):
 t=time.perf_counter_ns()
 reduced=which=='cv-jpeg8'
 src=cv.imdecode(sources[j],cv.IMREAD_REDUCED_COLOR_8 if reduced else cv.IMREAD_COLOR)
 t1=time.perf_counter_ns()
 if which=='HB-dense':
  cv.cvtColor(src,cv.COLOR_BGR2BGRA,dst=xs)
  hb(p,xs.ctypes.data,dst.ctypes.data,1)
  cv.cvtColor(dst,cv.COLOR_BGRA2BGR,dst=bgr)
 else:
  n=16 if which=='cv-linear16' else 8
  sm=src if reduced else cv.resize(src,(w//n,h//n),interpolation=(cv.INTER_LINEAR if n==16 else cv.INTER_AREA))
  s=math.sqrt((64/n)**2-(1/6 if n==16 else .25))
  bl=cv.GaussianBlur(sm,(0,0),s,borderType=cv.BORDER_REPLICATE)
  cv.resize(bl,(w,h),dst=bgr,interpolation=cv.INTER_LINEAR)
 t2=time.perf_counter_ns()
 enc=encode(bgr,90);t3=time.perf_counter_ns()
 return enc,[(t3-t)/1e6,(t1-t)/1e6,(t2-t1)/1e6,(t3-t2)/1e6]
names=['HB-dense','cv-area8','cv-linear16','cv-jpeg8']
rng=random.Random(248)
results={k:dict(times=[],psnr=[],encodedSize=[]) for k in names}
for i in range(-4,20):
 order=names.copy();rng.shuffle(order)
 for m in order:
  data,ts=do(m,i%2)
  if i>=0:
   results[m]['times'].append(ts)
   results[m]['encodedSize'].append(len(data))
   if i<2:results[m]['psnr'].append(psnr(data,i))
  del data
destroy(p)
for m,k in results.items():
 print(m,'median total/decode/filter incl packing/encode',np.median(k['times'],axis=0).round(4),'photos',[round(st.median(a[0] for a in k['times'][i::2]),4) for i in [0,1]],'dB',k['psnr'],flush=True)
Path('jpeg.json').write_text(json.dumps(results,indent=1))
