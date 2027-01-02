from compare_cpu import *
from quality import oracle,metrics
from measure import frame
import time,sys
home=Path(sys.argv[1])
a=Path(sys.argv[2])
r=Rivals(home)
w,h=map(int,sys.argv[3:5])
s=int(sys.argv[5])
x=frame(a,'kyoto',w,h)
y=np.empty_like(x)
print('radii',radii(s))
ref=oracle(x[:,:,:3],s)
for name in (sys.argv[6:] or list(IDS)+['fftf11','fftd11','fftd12','fftd13']):
    f,args,drop=r.job(name,s,x,y)
    f(*args)
    st=time.perf_counter()
    f(*args)
    t=time.perf_counter()-st
    drop(args[0])
    print(name,round(t*1e3,3),float(np.min(y[:,:,3])),metrics(y[:,:,:3],ref),flush=True)
