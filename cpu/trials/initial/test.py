import ctypes as c,numpy as np,sys,time,os
p=c.c_void_p;i=c.c_int
a=c.CDLL(os.path.dirname(__file__)+'/run.dylib')
a.build.restype=p
a.run.argtypes=[p,p,i,p,i,i,p]
a.release.argtypes=[p]
def test(w,h,s,modes,rep=9):
 x=np.random.default_rng(993).integers(256,size=(h,w,4),dtype=np.uint8);x[:,:,3]=255
 y=x.copy()
 q=a.build(w,h,s);assert q
 t=np.empty(6)
 print((w,h,s))
 for mode in modes:
  z=[]
  for _ in range(rep):
   a.run(q,x.ctypes.data,x.strides[0],y.ctypes.data,y.strides[0],mode,t.ctypes.data)
   z.append(t.copy())
  if mode==modes[0]:base=y.copy()
  print(mode,round(np.median(np.sum(z,1)),3),np.round(np.median(z,0),3),np.count_nonzero(y!=base),np.max(abs(y.astype(int)-base)),flush=True)
 a.release(q)
if __name__=='__main__':
 for s in (64,16,48,96):test(1344,864,s,list(map(int,sys.argv[1:])))
 test(1920,1080,64,list(map(int,sys.argv[1:])))
