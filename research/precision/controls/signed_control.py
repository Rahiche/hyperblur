"""Four grid control for benchmark 1. Queries use 4 signed weights, not a convex adjacent pair.
No dependencies on the benchmark notes verifier. Real K(v) at four rational variance knots.
The target domain is the four-class 23 x 23 case. All certificate decisions are integers.
Generate LUT with Python 3.10+ or check the saved table with --check.
"""
import csv,math,sys,functools
from pathlib import Path
from fractions import Fraction as F
assert __debug__
B=1<<14
Q=1<<48
X=1<<47
M=255
W=tuple(F(i*i,1024*10**8)-F(1,4) for i in (480000,621115,803716,1040000))
assert W[0]==2 and W[-1]==F(165,16) and all(a<b for a,b in zip(W,W[1:]))
J=range(12)
# Taking absolute values on each axis folds sign-symmetric entries.
masses=[1]+[2]*11
res=[i%4 for i in range(-11,12)]
powers=[i*i for i in J]
minimum=[min(i*i for i in range(-11,12) if i%4==k) for k in range(4)]
@functools.lru_cache(maxsize=8000)
def raw(a):
 # Exact x^(i²-minimum) in units of X^121. The minimum is constant in each residue.
 p=[pow(a,i*i-minimum[i%4])*X**(121-i*i+minimum[i%4]) for i in J]
 den=[4*sum(p[abs(j)] for j in range(-11,12) if j%4==k) for k in range(4)]
 assert den[1]==den[3]
 return p,den
def edges(a,b):
 lo,L=raw(a);hi,H=raw(b)
 return ([masses[i]*lo[i]*Q//H[i%4] for i in J],[-((-masses[i]*hi[i]*Q)//L[i%4]) for i in J])
def moment(a):return sum(t*i*i for i,t in enumerate(a))
@functools.lru_cache(maxsize=1000)
def locate(v):
 # Fast floating proposal for x. Endpoints checked by exact integer powers.
 lo=.5;hi=1.
 for _ in range(48):
  x=(lo+hi)/2;p=[x**t for t in powers];d=[4*sum(p[abs(j)] for j in range(-11,12) if j%4==k) for k in range(4)]
  if sum(masses[i]*i*i*p[i]/d[i%4] for i in J)<float(v):lo=x
  else:hi=x
 a=int(lo*X)-2048;b=int(hi*X)+2048
 assert 0<a<b<X
 assert moment(edges(a,a)[1])*v.denominator<Q*v.numerator<moment(edges(b,b)[0])*v.denominator
 return a,b
def prod(p):return [x*y for x in p for y in p]
def box(a,b):return tuple(prod(p) for p in edges(a,b))
K=[box(*locate(q)) for q in W]
def weights(v):
 p=list(map(math.log,W));z=math.log(v)
 a=[round(B*math.prod((z-p[i])/(p[j]-p[i]) for i in range(4) if i!=j)) for j in range(4)]
 a[max(range(4),key=lambda i:abs(a[i]))]+=B-sum(a)
 return tuple(a)
def verify(i,j,A):
 assert len(A)==4 and sum(A)==B and all(-32768<=k<32768 for k in A)
 def req(k):return W[i]+(W[i+1]-W[i])*F(k,2*M)
 l=locate(req(max(0,2*j-1)))[0];r=locate(req(min(2*M,2*j+1)))[1]
 assert l<r
 def side(s):return [sum(a*v for a,v in zip(A,col)) for col in zip(*(x[s ^ int(a<0)] for x,a in zip(K,A)))]
 low,high=side(0),side(1)
 def certify(a,b,depth=0):
  L,H=box(a,b)
  # Enclose each output-minus-target entry after each sign-aware product.
  # All true outputs have mass one. Thus 255/2 times the entrywise L1 norm
  # is the worst error for an image in [0,255], even with signed weights.
  v=255*sum(max(y-B*s,B*t-x) for x,y,s,t in zip(low,high,L,H))
  if 5*v<=8*(2*B*Q*Q):return 1,v
  m=(a+b)//2;assert depth<28 and a<m<b
  n,z=certify(a,m,depth+1);t,w=certify(m,b,depth+1)
  return n+t,max(z,w)
 return certify(l,r)
path=Path(__file__).with_name('signed_control.csv')
if '--check' not in sys.argv:
 with path.open('w') as f:
  w=csv.writer(f);w.writerow('segment,code,w0,w1,w2,w3'.split(','))
  for i in range(3):
   for j in range(M+1):w.writerow([i,j,*weights(W[i]+F(j,M)*(W[i+1]-W[i]))])
with path.open() as f:
 t=list(csv.reader(f))[1:]
assert len(t)==3*(M+1)
n=0;mx=0;l1=0
for k,row in enumerate(t):
 i,j,*a=map(int,row);assert (i,j)==divmod(k,M+1)
 m,v=verify(i,j,a);n+=m;mx=max(mx,v);l1=max(l1,sum(map(abs,a)))
print('Signed four-read construction verified. Width labels 48, 62.1115, 80.3716, 104.')
print('Cells',len(t),'closed subintervals',n,'guarantee <= 8/5 codes, maximum enclosure',mx/(2*B*Q*Q))
print('Maximum absolute coefficient sum',l1/B)
