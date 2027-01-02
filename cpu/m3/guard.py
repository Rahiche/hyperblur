from run import *
def guarded(w,h,imgs,n,pyramid=False):
 assert w%n==h%n==0
 l=w//n;k=h//n
 small=np.zeros((k+2,l+2,4),np.uint8)
 mid=np.empty_like(small);dst=np.zeros((h,w,4),np.uint8)
 sig=math.sqrt((64/n)**2-.25)
 r=math.ceil(4*sig)
 taps=cv.getGaussianKernel(2*r+1,sig,cv.CV_32F)
 chain=[]
 if pyramid:
  for i in range(1,n.bit_length()-1):
   chain.append(np.empty((h>>i,w>>i,4),np.uint8))
 def go(i):
  src=imgs[i];t=src
  for a in chain:
   t=cv.resize(t,(a.shape[1],a.shape[0]),dst=a,interpolation=cv.INTER_AREA)
  cv.resize(t,(l,k),dst=small[1:-1,1:-1],interpolation=cv.INTER_AREA)
  # Supply the true source edge. Clamping a reduced first cell instead
  # creates a visible bias, especially for thin lines on a frame border.
  for j in [0,-1]:
   small[j,1:-1]=cv.resize(src[j][None],(l,1),interpolation=cv.INTER_AREA)[0]
   small[1:-1,j]=cv.resize(src[:,j:j+1] if j==0 else src[:,-1:],(1,k),interpolation=cv.INTER_AREA)[:,0]
   small[j,0]=src[j,0];small[j,-1]=src[j,-1]
  cv.sepFilter2D(small,-1,taps,taps,dst=mid,borderType=cv.BORDER_REPLICATE)
  return cv.resize(mid[1:-1,1:-1],(w,h),dst=dst,interpolation=cv.INTER_LINEAR)
 return go

def trial(w,gcd=False):
 h=w*9//16
 cv.setNumThreads(-1 if gcd else 0)
 xs=init(w,h)
 base,p=functions(w,h,xs)
 n=16 if w==3840 else 8
 trials={};fns={k:base[k] for k in ['HB-sparse','HB-dense','cv-linear24']}
 for size in [n,24]:fns['cv-guard'+str(size)]=guarded(w,h,xs,size)
 fns['cv-pyramid'+str(n)]=guarded(w,h,xs,n,True)
 cases=list(fns)
 for name in cases:trials[name]=dict(ms=[],cpu=[],quality=[],checks=[])
 for session in range(3):
  rng=random.Random(882+session)
  for j in range(-4,20):
   rng.shuffle(cases);i=j%4
   for name in cases:
    f=fns[name]
    cpu=time.process_time_ns();t=time.perf_counter_ns()
    z=f(i)
    dt=(time.perf_counter_ns()-t)/1e6;ct=(time.process_time_ns()-cpu)/1e6
    if j>=0:
     row=trials[name];row['ms'].append(dt);row['cpu'].append(ct)
     if j<4 and session==0:row['quality'].append(metric(z,i))
     check=int(z[::97,::151,:3].sum())
     if j>=4 or session>0:assert check==row['checks'][i]
     row['checks'].append(check)
 destroy(p)
 for name,data in trials.items():
  e=step(1152,384);f=e.copy();f[:,:585,:3]=0
  if 'guard' in name or 'pyramid' in name:
   fn=guarded(1152,384,[e,f],24 if '24' in name else n,'pyramid' in name)
   data['edge']=[edge(fn(i)) for i in (0,1)]
  else:
   data['edge']=json.loads(Path(f'core-{w}-fast.json').read_text())[name]['edge']
  x=data['ms']
  print(w,name,'median',round(st.median(x),4),'by run',[round(st.median(x[i:i+20]),4) for i in (0,20,40)],'quality',round(st.mean(a[0] for a in data['quality']),3),'edge',data['edge'],flush=True)
 Path(f'guard{"-gcd" if gcd else ""}-{w}.json').write_text(json.dumps(trials,indent=1))
if __name__=='__main__':
 for w in [3840,1920]:trial(w,'multi' in sys.argv)
