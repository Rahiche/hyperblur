from test import *
for w,h in [(1344,864),(3840,2160)]:
 for s in (16,48,96):
  x=np.full((h,w,4),120,dtype=np.uint8);y=x.copy();ts=np.empty(6)
  q=a.build(w,h,s);a.release(q);t=[]
  for z in range(6):
   aa=time.perf_counter_ns()
   q=a.build(w,h,s);b=time.perf_counter_ns()
   a.run(q,x.ctypes.data,w*4,y.ctypes.data,w*4,4816,ts.ctypes.data)
   c=time.perf_counter_ns();a.run(q,x.ctypes.data,w*4,y.ctypes.data,w*4,4816,ts.ctypes.data)
   dd=time.perf_counter_ns();a.release(q);e=time.perf_counter_ns()
   t.append(np.diff([aa,b,c,dd,e])*1e-6)
  print(w,s,np.round(np.median(t,0),3))
