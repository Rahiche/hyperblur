"""Sharper rounded certificates. Rounded upper uses both signed endpoints, lower uses a tighter secant."""
import json,csv
from itertools import pairwise
from rounding import m,Q,U,cuts
from laws import norm,kernels
import numpy as np
from scipy.optimize import root
def adapted(den):
 def obj(w,ret=False):
  s=(np.r_[48,w,104]/32)**2-.25
  K=kernels(s,4,9)[0]
  t=np.linspace(.4,.58,181)
  a=s[:-1]+t[:,None]*np.diff(s)
  X=kernels(a.ravel(),4,9)[0].reshape(len(t),5,19,19)
  z=.5/den
  y=np.array([norm(K[:-1]+(t[:,None,None,None]+b)*np.diff(K,axis=0)-X) for b in [-z,z]])
  return np.max(y,axis=(0,1)) if ret else np.diff(y.max(axis=(0,1)))
 s0=np.sqrt(1024*(np.array(json.load(open('certificates/rounding.json'))['knots'])/Q+.25))
 sol=root(obj,s0[1:-1],tol=1e-11)
 assert sol.success
 print('proposal',den,sol.x,obj(sol.x,True),flush=True)
 return cuts(np.rint(np.r_[48,sol.x,104]*10000).astype(int).tolist())
def upper(knots,den):
 K=[];cor=0
 for u in knots:
  k,loss=m.bracket(u);K.append((u,k));cor=max(cor,loss)
 seg=list(pairwise(K))
 def test(a,b,k0,k1):
  budget=2*U-m.dist(k0,k1)-3*m.E-cor
  for (u,f),(w,g) in seg:
   if u>b or w<a:continue
   d=2*den*(w-u);bs=d*budget
   for v in (max(a,u),min(b,w)):
    for shift in [u-w,w-u]:
     t=min(d,max(0,2*den*(v-u)+shift))
     if 255*sum(abs(d*z-(d-t)*x-t*y) for x,y,z in zip(f,g,k0))>bs:return False
  return True
 return m.prove(test)
def lower(a,b,den):
 A=m.bracket(a)[0];B=m.bracket(b)[0]
 # Choose a candidate mask on an interior fine grid. The maximizer need not be proved.
 grid=np.linspace(.40,.58,181)
 pts=np.array([a+(b-a)*i//1000 for i in range(400,581)])
 X=kernels(np.array([float(x)/Q for x in pts]),4,9)[0][:,9:,9:]
 D=kernels(np.array([a/Q,b/Q]),4,9)[0][:,9:,9:]
 diff=D[0]+grid[:,None,None]*(D[1]-D[0])-X
 weights=np.r_[1,[2]*9]
 val=255*weights@(np.maximum(diff,0))@weights
 v=int(pts[val.argmax()])
 C=m.bracket(v)[0]
 mask=[i for i,(p,q,t) in enumerate(zip(A,B,C)) if (b-v)*p+(v-a)*q>(b-a)*t]
 def f(k):return 510*sum(k[i] for i in mask)
 L,R=f(A),f(B)
 def line(x):return (b-x)*L+(x-a)*R-(b-a)*(U//100000)
 rad=(m.end-m.start)//(2*den)+1
 assert a<v-rad<v+rad<b and (2*rad)*den>m.end-m.start
 gain=abs(line(a)-line(b))//(2*den+1)
 def test(l,u,k0,k1):
  outside=l<=a or u>=b;inside=not(l>v+rad or u<v-rad)
  if not (outside or inside):return True
  y=f(k0);drift=m.dist(k0,k1)+4*m.E
  if outside and (b-a)*(y-drift)<max(line(l),line(u)):return False
  if inside and (b-a)*(y+drift+2*U)>=min(line(l),line(u))+gain:return False
  return True
 return [m.prove(test),a,b,v,rad,line(a),line(b),gain,mask]
if __name__=='__main__':
 assert __debug__
 saved={}
 for den in (2047,4095,8191):
  ks=adapted(den)
  assert len(ks)==6 and ks[0]==m.start and ks[-1]==m.end and all(a<b for a,b in pairwise(ks))
  try:lo=[lower(a,b,den) for a,b in pairwise(ks)]
  except ArithmeticError:lo=[]
  print('gaps',den,[x[0] for x in lo],flush=True)
  try:hi=upper(ks,den)
  except ArithmeticError:hi=0
  print('six levels, upper',den,hi,flush=True)
  assert not(hi and lo)
  saved[den]=dict(knots=ks,masks=lo,leaves=hi)
  open('certificates/threshold.json','w').write(json.dumps(saved))
