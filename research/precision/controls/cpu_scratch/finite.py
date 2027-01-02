import numpy as np,csv,math
from math import floor,ceil
import itertools
def phase(h,s,a):
 i=np.arange(-3,5)
 out=[]
 for u in np.arange(h)/h:
  coeffs=[math.prod((u-k)/(j-k) for k in i if j!=k) * math.exp(a*((j-u)*h/s)**2) for j in i]
  out.append(np.array(coeffs)/math.fsum(coeffs))
 return np.array(out)
def conv(s,a,n,v):
 h=int(s/4)
 R=ceil(5*s)
 z=phase(h,s,a)
 g=np.exp(-.5*(np.arange(-R,R+1)/s)**2);g/=g.sum()
 if v:
  # Offset from a knot to a pixel. Form reversed atom of each phase at its exact offset.
  r=4*h-1
  src=np.zeros(2*r+1)
  for m,w in enumerate(z):
   for j,val in enumerate(w,-3):
    if val:src[r+m-h*j]+=val
  assert abs(src.sum()-h)<1e-12
  src/=h
  c=ceil(R/h)+1
  t=np.arange(-c,c+1)
  gauss=np.zeros(2*c*h+1)
  gauss[::h]=np.exp(-.5*(t*h/s)**2)*np.clip(.5+(R+.5)/h-abs(t),0,1)
  b=np.convolve(gauss/gauss.sum(),src)
 else:b=g
 atoms=[]
 for p in z:
  x=np.zeros(7*h+1);x[::h]=p
  atoms.append(np.convolve(x,b))
 A=np.empty((n,n));G=np.empty((n,n))
 def fold(w,x):
  return np.bincount(np.clip(np.arange(len(w))+x,0,n-1),weights=w,minlength=n)
 for i in range(n):
  A[i]=fold(atoms[i%h],(i//h-3)*h-(len(b)-1)//2)
  G[i]=fold(g,i-R)
 return A,G
def full(x,g,Y,H):
 good=g>0
 delta=(x-g)[good]
 g0=g[good]
 rank=np.argsort(delta/g0)
 pp=lambda a:np.r_[0,a[rank].cumsum()]
 p=pp(delta);q=pp(g0)
 D=Y-H
 T=np.divide(-D,Y,where=Y!=0,out=np.zeros_like(D))
 i=np.searchsorted((delta/g0)[rank],T)
 E=np.where(Y==0,H, np.sign(Y)*(Y*(p[-1]-2*p[i])+D*(q[-1]-2*q[i]))) + np.abs(Y)*np.abs(x[~good]).sum()
 return 127.5*E.sum(axis=1)
def run(ref):
 s,a=float(ref['sigma']),float(ref['coefficient'])
 h=int(s/4)
 X,G=conv(s,a,1152,False)
 Y,H=conv(s,a,800,True)
 dx=abs(X-G).sum(axis=1)*127.5
 dy=abs(Y-H).sum(axis=1)*127.5
 def one(x,y):
  return 127.5*abs(np.outer(X[x],Y[y])-np.outer(G[x],H[y])).sum()
 L=one(int(ref['x']),int(ref['y']))
 U=dx.max()+dy.max()*(1+dx.max()/127.5)
 d=max(abs(x-float(ref[k])) for x,k in zip((dx.max(),dy.max(),L,U),('Dx','Dy','witness','bound')))
 assert d<1e-10,(ref,d)
 # For each x phase choose a full-support column. Folding identical signed product errors onto the same x can only decrease l1.
 m=(ceil(ceil(5*s)/h)+3)*h
 assert m+4*h+ceil(5*s)<1152
 if a not in (0,.25,.236782839687907,.5):return
 best=(0,0,0)
 for x in range(m,m+h):
  if dx[x]+dy.max()*(1+dx[x]/127.5)<best[0]-1e-11:continue
  e=full(X[x],G[x],Y,H)
  best=max(best,(e.max(),x,e.argmax()))
 v,x,y=best
 assert abs(one(x,y)-v)<1e-12,(v,x,y,one(x,y))
 print(s,a,'discrepancy',d,'L max U (microcode)',L*1e6,v*1e6,U*1e6,'at',x,y,flush=True)
for r in csv.DictReader(open('Evidence/results/operator.csv')):
 if r['width']=='1152':run(r)
