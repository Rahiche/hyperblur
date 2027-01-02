"""Second arithmetic pass, Python >= 3.10 (assertions on).
Usage: python3 -B check_counts.py /path/to/HyperBlur/benchmarks/scale
Imports only the coefficient producer. Separately encodes the published gap endpoints.
Retains the conditional likelihood-ratio argument. See review for proof obligations.
"""
import sys,functools,itertools,math
if not __debug__: raise RuntimeError("assertions required")
if len(sys.argv)>1:sys.path.insert(0,sys.argv[1])
from banks import bank,DEN
Q=2**57
U=2*Q**2                         # distance unit
E=255*24*Q                       # upper bound on 255 L1/2 for a truncated reference, scaled by U
V=2048                           # upper bound on variance floor loss, scaled by Q
start,end=2*Q,165*Q//16
radius=11
xx=range(-11,12)
gaps=[[480000,532496,596455,667471,744394,830066,927188,1037230],
      [480000,558217,653822,761802,888075,1039165],
      [480000,603607,757044,949128],[480000,710000,1040000]]
assert sum(i*i for i in xx)<V
def prod(a):return [u*v for u in a for v in a]
def dist(a,b):return 255*sum(map(abs,map(int.__sub__,a,b)))
def state(a):
 # Sum +/- entries on each axis first. This preserves L1 distances by sign symmetry.
 return sum(i*i*t for i,t in enumerate(a)),prod(a)
@functools.lru_cache(maxsize=12000)
def ref(i,d):
 # x=i/2^d. Absolute-coordinate marginal floors. Use separate normalizers.
 p=[i**(j*j)*2**(d*(radius*radius-j*j)) for j in xx]
 den=[c*sum(p[r::c]) for r in range(c)]
 w=[Q*t//den[k%c] for k,t in enumerate(p)]
 assert w==w[::-1]
 return state([w[radius]]+[2*t for t in w[radius+1:]])
def bracket(v):
 d=44
 a,b=2**(d-1),2**d
 while b-a>1:
  m=(a+b)//2
  if ref(m,d)[0]<v:a=m
  else:b=m
 lo,hi=ref(a-1,d),ref(b+1,d)
 assert lo[0]+V<v<=hi[0]
 return lo[1],dist(lo[1],hi[1])+3*E
def prove(test):
 def walk(i,d,left,right):
  a=max(start,left[0]);b=min(end,right[0]+V)
  if a>b:return 0
  if test(a,b,left[1],right[1]):return 1
  if d>=34:raise ArithmeticError((a/Q,b/Q))
  z=ref(2*i+1,d+1)
  return walk(2*i,d+1,left,z)+walk(2*i+1,d+1,z,right)
 a,b=ref(1,1),ref(2,1)
 assert a[0]+V<start<end<b[0]
 return walk(1,1,a,b)
def upper(n,limit,fitted):
 levels=[];corrections=[0]
 for w in bank(n,'fit' if fitted else 'log',c):
  assert min(w)>=0
  assert all(c*sum(w[abs(i)] for i in xx if i%c==r)==DEN for r in range(c))
  v,k=state([w[0]*Q//DEN]+[2*t*Q//DEN for t in w[1:]])
  if not fitted:
   k,e=bracket(v)
   corrections.append(e)
  levels.append((v,k))
 assert levels[0][0]==start and levels[-1][0]==end
 seg=list(itertools.pairwise(levels))
 assert all(a<b for (a,k),(b,l) in seg)
 def test(a,b,k0,k1):
  # For a fixed K(left) the norm of the difference to an affine function is
  # convex. Only the two clipped endpoints of each intersected segment matter.
  budget=limit*U-dist(k0,k1)-3*E-max(corrections)
  for (u,h),(z,k) in seg:
   if a>z or b<u:continue
   avail=510*budget-dist(h,k)
   for p in (max(a,u),min(b,z)):
    val=255*sum(abs((z-u)*x-(z-p)*y-(p-u)*t) for x,y,t in zip(k0,h,k))
    if val*510>avail*(z-u):return False
  return True
 return prove(test)
def witness(a,b):
 A=bracket(a)[0];B=bracket(b)[0]
 def candidate(pos):
  v=a+(b-a)*pos//100
  C=bracket(v)[0]
  mask=[i for i,(r,s,t) in enumerate(zip(A,B,C)) if (b-v)*r+(v-a)*s>(b-a)*t]
  def f(k):return 510*sum(k[i] for i in mask)
  L,R=f(A),f(B)
  def line(x):return (b-x)*L+(x-a)*R-(b-a)*(U//320)
  return line(v)-(b-a)*f(C),v,f,line,mask
 return max((candidate(j) for j in range(38,62)),key=lambda t:t[0])
def lower(a,b,tol):
 _,v,f,line,mask=witness(a,b)
 rad=(end-start)//1020+1
 assert a<v-rad<v+rad<b and 2*rad*510>end-start
 def test(l,r,k0,k1):
  outside=l<=a or r>=b
  inside=not (l>v+rad or r<v-rad)
  if not (inside or outside):return True
  y=f(k0);drift=dist(k0,k1)+4*E
  if outside and (b-a)*(y-drift)<max(line(l),line(r)):return False
  if inside and (b-a)*(y+drift+tol*U)>=min(line(l),line(r)):return False
  return True
 return prove(test)
if __name__=="__main__":
 for c in (1,4):
  ref.cache_clear()
  for tol,raw in zip((1,2,4,8),gaps):
   cuts=[v*v*Q//(1024*10**8)-Q//4 for v in raw]
   assert cuts[0]==start and cuts[-1]<=end
   trials=[lower(a,b,tol) for a,b in itertools.pairwise(cuts)]
   print(c,'classes, witness depth',tol,'codes,',len(trials),'disjoint gaps,',sum(trials),'intervals')
   for fitted in (False,True):
    if (fitted and tol==1) or (not fitted and tol==8):continue
    eps=tol//(1+int(fitted))
    print('  tolerance',eps,'fitted' if fitted else 'exact knots','minimum',len(cuts)+1,'upper pieces',upper(len(cuts)+1,eps,fitted),flush=True)
