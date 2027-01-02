from shared import *
from functools import lru_cache
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor,as_completed
tick=time.perf_counter_ns
BL=bind(ct.CDLL('./blender.so'),'blender',None,V,V,I,I,F)
lib=ct.CDLL('./hb.so')
HB=bind(lib,'hb',None,V,V,V,I,I)
plan=lru_cache(None)(bind(lib,'plan',V,I,I,I,I,I))
base={16:8,32:16,48:16,64:32,96:32}
def options(mode,s):
 t=base[s]
 if mode=='jpeg':
  return (['b1','h1.'+str(t),'f1.'+str(t//2)]+['h8.'+str(x) for x in [t,t//2] if x>=8]+
          [c+'8.'+str(x) for x in [8,16,32] if x<=t for c in ['c','r','q']]+
          [c+'1.'+str(x) for x in [t,t//2] for c in ['q','c','m','r']])
 return ['b']+[c+str(k) for c in ('h','f') for k in (t,t//2)]+[c+str(k) for k in (t,t//2,t//4) for c in (['c','m','q','l','v'] if mode=='u8' else ['c','m','l'])]
def parse(name,mode):
 if mode=='jpeg':
  return name[0],int(name[1]),int(name.split('.')[1]) if '.' in name else 0
 return name[0],1,int(name[1:] or 0)
@lru_cache(None)
def kernel(s,t):
 sig=math.sqrt((s/t)**2-1/4+1/(12*t*t))
 return cv.getGaussianKernel(2*math.ceil(sig*4)+1,sig,cv.CV_32F)
def cvfilter(src,dst,c,s,t,d):
 w,h=W//t,H//t
 mid=src
 if c=='m':
  while mid.shape[1]>w:
   mid=cv.resize(mid,None,fx=.5,fy=.5,interpolation=cv.INTER_AREA)
 elif t>d:mid=cv.resize(src,(w,h),interpolation=cv.INTER_AREA)
 # Sample the true outermost row/column even at large reduction factors.
 a=cv.copyMakeBorder(mid,1,1,1,1,cv.BORDER_REPLICATE)
 if t>d:
  a[0,1:-1]=cv.resize(src[:1],(w,1),interpolation=cv.INTER_AREA)[0]
  a[-1,1:-1]=cv.resize(src[-1:],(w,1),interpolation=cv.INTER_AREA)[0]
  a[1:-1,0]=cv.resize(src[:,:1],(1,h),interpolation=cv.INTER_AREA)[:,0]
  a[1:-1,-1]=cv.resize(src[:,-1:],(1,h),interpolation=cv.INTER_AREA)[:,0]
  a[0,0]=src[0,0];a[0,-1]=src[0,-1];a[-1,0]=src[-1,0];a[-1,-1]=src[-1,-1]
 g=kernel(s,t)
 tmp=cv.sepFilter2D(a,cv.CV_32F if c in 'qv' else -1,g,g,borderType=cv.BORDER_REPLICATE)
 if c in 'ql':
  x=cv.resize(tmp,(W+2*t,H+2*t),interpolation=cv.INTER_LINEAR)
  if c=='q':cv.convertScaleAbs(x[t:-t,t:-t],dst=dst)
  else:np.copyto(dst,x[t:-t,t:-t])
 elif c=='v':
  x=cv.resize(tmp[1:-1,1:-1],(W,H),interpolation=cv.INTER_LINEAR)
  cv.convertScaleAbs(x,dst=dst)
 else:
  cv.resize(tmp[1:-1,1:-1],(W,H),dst=dst,interpolation=cv.INTER_LINEAR)
def arrays():
 global uout,fout,fin,bgrout
 bgrout=np.empty((H,W,3),np.uint8)
 uout=np.empty((H,W,4),np.uint8)
 fout=np.empty_like(uout,np.float32)
 fin=np.empty_like(fout)
def norm(a):
 return cv.multiply(a,(1/255.,)*4,dst=fin,dtype=cv.CV_32F)
def run(src,mode,s,name):
 c,d,t=parse(name,mode)
 fp=mode=='float'
 dst=fout if fp else uout
 b=plan(W,H,s,t,4 if c=='f' else 3) if c in 'hf' else None
 start=tick()
 if mode=='jpeg':
  a=cv.imdecode(src,cv.IMREAD_REDUCED_COLOR_8 if d==8 else cv.IMREAD_COLOR)
  if c=='r':src=a;dst=bgrout
  else:src=cv.cvtColor(a,cv.COLOR_BGR2BGRA)
  before=tick()
 else:before=start
 if c in 'hf':HB(b,src.ctypes.data,dst.ctypes.data,d,fp)
 elif c=='b':
  frame=src if fp else norm(src)
  BL(frame.ctypes.data,fout.ctypes.data,W,H,s)
  if not fp:cv.convertScaleAbs(fout,dst=dst,alpha=255)
 else:cvfilter(src,dst,c,s,t,d)
 after=tick()
 if mode=='jpeg':
  dst=enc(dst,90)
  end=tick()
 else:end=after
 return dst,((end-start)/1e6,(before-start)/1e6,(after-before)/1e6,(end-after)/1e6)
def pixels(dst,mode):
 if mode=='jpeg':dst=cv.imdecode(dst,cv.IMREAD_COLOR)
 assert dst.shape[:2]==(H,W)
 return dst
def metrics(dst,mode,idx,target):
 xs,ys=xy(idx)
 a=pixels(dst,mode)[np.ix_(ys,xs)][:,:,:3].astype(np.float64)
 if mode=='float':a*=255
 diff=np.abs(a-target)
 edge=np.concatenate((diff[0],diff[-1],diff[:,0],diff[:,-1]))
 return [round(float(x),5) for x in (10*np.log10(255**2/(diff**2).mean()),np.quantile(diff,.99),diff.max(),np.sqrt((edge**2).mean()))]
def inputs(buf):
 a=cv.cvtColor(cv.imdecode(buf,cv.IMREAD_COLOR),cv.COLOR_BGR2BGRA)
 return {'jpeg':buf,'float':a.astype(np.float32)/255,'u8':a}
def edge_probe():
 arrays();rows=[]
 for shift in (0,3,8,13,16,21,25,30):
  a=np.zeros((H,W,3),np.uint8)
  a[:,W//2+shift:,0]=255;a[H//2+shift:,:,1]=255;a[:,:,2]=a[:,:,0]
  for mode,src in inputs(enc(a,95)).items():
   for s in sigmas:
    for name in options(mode,s):
     dst,_=run(src,mode,s,name);u=pixels(dst,mode)
     def est(line):
      y=line.astype(np.float64)
      if mode!='float':y/=255
      lo,hi=np.interp([.1,.9],np.maximum.accumulate(y),np.arange(len(y)))
      return round((hi-lo)/2.5631031310892,4)
     rows.append(dict(mode=mode,sigma=s,name=name,shift=shift,x=est(u[H//4,:,0]),y=est(u[:,W//4,1])))
 write('edges.csv',rows)
def work(cpuslot,indices,stage,spec,reps):
 if cpuslot>=0:os.sched_setaffinity(0,{cpuslot})
 arrays();rows=[]
 for j,i in enumerate([0]+indices):
  inp=inputs(np.fromfile(f'data/{i}.jpg',np.uint8))
  rng=random.Random(721223+i)
  groups=[(mode,s) for mode in spec for s in sigmas if spec[mode].get(str(s))]
  rng.shuffle(groups)
  for mode,s in groups:
   methods=spec[mode][str(s)].copy()
   ts=defaultdict(list);q={}
   target=np.load(f'data/{i}-{s}.npy') if j else None
   for rep in range(reps if j else 1):
    rng.shuffle(methods)
    for name in methods:
     dst,tt=run(inp[mode],mode,s,name)
     if j:
      ts[name].append(tt)
      if rep==reps-1:q[name]=metrics(dst,mode,i,target)
   for name,v in ts.items():
    row=dict(i=i,cpu=cpuslot,mode=mode,sigma=s,name=name)
    row.update(zip(['psnr','p99','max','edge_rmse'],q[name]))
    for k,key in enumerate(['ms','decode','kernel','encode']):
     if k==0 or mode=='jpeg':row[key]=round(st.median(t[k] for t in v),4)
    for n,t in enumerate(v):row['t'+str(n)]=round(t[0],4)
    rows.append(row)
  if cpuslot==CPUS[0] and (j%5==0 or j==len(indices)):status(stage,j,'of',len(indices),'per worker')
 return rows
def cores():
 seen=set();cpus=[]
 if not hasattr(os,'sched_getaffinity'):return [-1]
 for i in sorted(os.sched_getaffinity(0)):
  k=Path(f'/sys/devices/system/cpu/cpu{i}/topology/thread_siblings_list').read_text()
  if k not in seen:cpus.append(i);seen.add(k)
 return cpus[:4]
CPUS=cores()
def bench(stage,spec,indices,reps):
 start=tick()
 status(stage,'cpus',CPUS)
 Path(stage+'.json').write_text(json.dumps(dict(cpu=CPUS,spec=spec,indices=indices,reps=reps),indent=1))
 with ProcessPoolExecutor(len(CPUS)) as pool:
  jobs=[pool.submit(work,c,indices[j::len(CPUS)],stage,spec,reps) for j,c in enumerate(CPUS)]
  rows=sum([j.result() for j in as_completed(jobs)],[])
 rows.sort(key=lambda a:(a['i'],a['mode'],a['sigma'],a['name']))
 for r in rows:
  for k in ('decode','kernel','encode'):r.setdefault(k,'')
 write(stage+'.csv',rows)
 status(stage,'rows',len(rows),'seconds',round((tick()-start)/1e9,1))
if __name__=='__main__':
 stage=sys.argv[1]
 if stage=='cal':
  Path('cv.txt').write_text(cv.getBuildInformation()+'\nIPP = '+str(cv.ipp.useIPP())+'\nOptimized = '+str(cv.useOptimized())+'\nThreads = '+str(cv.getNumThreads()))
  edge_probe()
  bench(stage,{m:{str(s):options(m,s) for s in sigmas} for m in ['u8','float','jpeg']},list(range(30)),2)
 else:
  spec=json.loads(Path('selection.json').read_text())
  bench(stage,spec,list(range(30,330)),3)
