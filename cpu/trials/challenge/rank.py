import numpy as np,math
for n in range(4,9):
 for s in [8,12,16,20]:
  errs=[];sl=[]
  for x in range(s):
    j=np.arange(n)-(n-1)//2+(x*2>s and n%2==1)
    t=np.arange(-480,480)
    g=lambda x: np.exp(-.5*((t-x)/64)**2)/(64*(2*np.pi)**.5)
    a=np.stack([g(i*s) for i in j],1)
    b=g(x)
    d=np.linalg.lstsq(a,b,rcond=None)[0];d/=d.sum()
    errs.append(np.linalg.norm(a@d-b,1)*128);sl.append(np.linalg.norm(d,1))
  print(n,s,round(max(errs)*1e6,3),round(np.mean(errs)*1e6,3),max(sl))
