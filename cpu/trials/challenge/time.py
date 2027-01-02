from run import *
d=Path(sys.argv[1]);apps=Apps(d)
x=bench.load(d,'city',3840,2160);y=np.empty_like(x)
methods=sys.argv[2:];t={m:[] for m in methods}
for i in range(12):
 random.shuffle(methods)
 for m in methods:
  a=now();f,p,free=apps.job(m,64,x,y);b=now();f(*p);z=now();free(p[0]);end=now()
  if i>1:t[m].append(np.array([b-a,z-b,end-z,end-a])*1e-6)
for m in t:print(m,np.median(t[m],0).round(3))
