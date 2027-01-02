"""Independent of optimization. Exact integers and rational endpoints certify a 19x19 four-response representation.
Run Python 3 with assertions enabled. The float bisection only proposes a bracket, verified by integer bounds.
"""
import csv,math,sys,functools,itertools
from pathlib import Path
from fractions import Fraction as F
assert __debug__
D=Path(__file__).resolve().parent
B=1<<22;Q=1<<48;X=1<<47;N=128
W=tuple(F(i,16) for i in [32,52,88,165])
J=range(10);m=[1]+[2]*9
m0=[min(i*i for i in range(-9,10) if i%4==k) for k in range(4)]
@functools.lru_cache(maxsize=4096)
def raw(a):
 assert 0<a<X
 p=[a**(i*i-m0[i%4])*X**(81-i*i+m0[i%4]) for i in J]
 den=[4*sum(p[abs(j)] for j in range(-9,10) if j%4==k) for k in range(4)]
 assert den[1]==den[3]
 return p,den
def edges(a,b):
 assert a<=b
 l,L=raw(a);h,H=raw(b)
 return [m[i]*l[i]*Q//H[i%4] for i in J],[-((-m[i]*h[i]*Q)//L[i%4]) for i in J]
def moment(p):return sum(y*i*i for i,y in enumerate(p))
@functools.lru_cache(maxsize=1024)
def locate(v):
 lo=.5;hi=1.
 for _ in range(48):
  x=(lo+hi)/2;p=[x**(i*i) for i in J];d=[4*sum(p[abs(j)] for j in range(-9,10) if j%4==k) for k in range(4)]
  if sum(m[i]*i*i*p[i]/d[i%4] for i in J)<float(v):lo=x
  else:hi=x
 a=int(lo*X)-2048;b=int(hi*X)+2048
 assert 0<a<b<X and moment(edges(a,a)[1])<Q*v<moment(edges(b,b)[0])
 return a,b
def product(p):return [x*y for x in p for y in p]
def knot(v):return tuple(product(t) for t in edges(*locate(v)))
def read(name):return [[int(k) for k in r] for r in csv.reader((D/name).open())]
def lower():
 A=[knot(F(v)) for v in (2,3,7,F(165,16))]
 Z=read('faces.csv');assert len(Z)==8
 bound=10**100
 for r,tail in zip(Z,itertools.product([-1,1],repeat=3)):
  assert len(r)==100 and max(map(abs,r))<=32767
  for (l,h),s in zip(A,(1,)+tail):
   low=sum(s*c*(a if s*c>=0 else b) for c,a,b in zip(r,l,h))
   bound=min(bound,low)
 # Other eight cube vertices are the negatives of the first eight.
 val=F(255*bound,2*32767*Q**2)
 assert val>F(16,5)
 print('Three continuous coordinates impossible at 3.2 codes or below. Minimum certified face margin',float(val))
def upper():
 A=[knot(v) for v in W]
 rows=read('bank.csv')
 assert len(rows)==N+1
 L=[];H=[]
 for j,w in enumerate(rows):
  assert len(w)==4 and sum(w)==B and max(map(abs,w))<1<<24
  assert sum(q*r for q,r in zip(W,w))==B*(2+F(133*j,16*N))
  def side(s):
   return [sum(a*v for a,v in zip(w,col)) for col in zip(*(x[s^int(a<0)] for x,a in zip(A,w)))]
  l,h=side(0),side(1)
  assert min(l)>=0 and all(a<=b for a,b in zip(l,h)),(j,min(l))
  L.append(l);H.append(h)
 print('All endpoint kernels nonnegative. Unit mass, requested moment, max sum of absolute coefficients',max(sum(map(abs,r)) for r in rows)/B)
 # Piecewise linear in variance between adjacent rational coefficient rows.
 # t in [0,1] = ((v-2)*16*N-133*j)/133. Bracket t in units of 1/(133*Q).
 scale=133*Q;den=2*B*Q*Q*scale
 leaves=0;worst=0
 for j in range(N):
  a=locate(2+F(133*j,16*N))[0];b=locate(2+F(133*(j+1),16*N))[1]
  l=L[j];h=H[j]
  dl=[y-x for x,y in zip(l,L[j+1])]
  dh=[y-x for x,y in zip(h,H[j+1])]
  def cell(x,y,depth):
   nonlocal worst,leaves
   pl,ph=edges(x,y)
   lo=max(0,16*N*(moment(pl)-2*Q)-j*scale)
   hi=min(scale,16*N*(moment(ph)-2*Q)-j*scale)
   if lo>hi:return
   t0=product(pl);t1=product(ph)
   err=255*sum(max((v-B*z)*scale+e*(hi if e>=0 else lo),(B*r-u)*scale-d*(lo if d>=0 else hi)) for u,v,d,e,z,r in zip(l,h,dl,dh,t0,t1))
   if 10*err<=19*den:
    worst=max(worst,err);leaves+=1;return
   mid=(x+y)//2
   assert x<mid<y and depth<25,(j,depth,err/den)
   cell(x,mid,depth+1);cell(mid,y,depth+1)
  cell(a,b,0)
 print('Closed intervals',leaves,'max certified upper bound in codes',worst/den)
if __name__=='__main__':lower();upper()
