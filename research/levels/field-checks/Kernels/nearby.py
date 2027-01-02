"""Exact interval stress test. Same anchors, LUT and variance interval throughout.
Positive tests use 4 residue classes. Failures are specific to unchanged tables.
"""
from pathlib import Path
import csv,itertools
from fractions import Fraction as F
from functools import lru_cache
if not __debug__:raise RuntimeError('Enable assertions')
here=Path(__file__).resolve().parent
def data(f):
 with (here/f).open() as g:return [list(map(int,q)) for q in csv.reader(g)]
bank=data('bank.csv');B=1<<22;D=1<<52;S=1<<88
assert len(bank)==129
def examine(R,C,negative=None):
 J=range(R+1);I=range(-R,R+1)
 mult=[1]+[2]*R
 square=[i*i for i in J]
 @lru_cache(None)
 def power(n):
    assert 0<n<=D
    f=[n**e*D**(R**2-e) for e in square]
    d=[C*sum(f[abs(j)] for j in I if j%C==r) for r in range(C)]
    return f,d
 def sign(n,v):
    f,d=power(n)
    # Common positive denominator. Clear exactly before comparison.
    import math
    denom=math.prod(d)
    mass=[sum(mult[i]*f[i]*square[i] for i in J if i%C==k) for k in range(C)]
    return sum(n*math.prod(d[:k]+d[k+1:]) for k,n in enumerate(mass))*v.denominator < v.numerator*denom
 @lru_cache(None)
 def point(v):
    a,b=D//2,D
    assert sign(a,v) and not sign(b,v)
    while b-a>1:
        z=(a+b)//2
        if sign(z,v):a=z
        else:b=z
    return a,b
 def bounds(a,b):
    p,d=power(a);q,e=power(b)
    lo=[u*S//e[i%C] for i,u in enumerate(p)]
    hi=[-(-u*S//d[i%C]) for i,u in enumerate(q)]
    return lo,hi
 def axis(x):return sum(a*b*i*i for i,(a,b) in enumerate(zip(x,mult)))
 def prod(p):return [p[i]*p[k]*mult[i]*mult[k] for i in J for k in J]
 def ker(a,b):return tuple(map(prod,bounds(a,b)))
 def goal(v):return ker(*point(v))
 def combine(w):
    assert sum(w)==B and sum(a*j for a,j in zip(knots,w))==B*query(k)
    return tuple([sum(i*j for i,j in zip(w,col)) for col in zip(*(m[side^int(a<0)] for a,m in zip(w,samples)))] for side in [0,1])
 def query(k):return 2+F(133*k,2048)
 knots=(F(2),F(13,4),F(11,2),F(165,16))
 samples=list(map(goal,knots))
 errors=[];worst=F(0);cells=0
 for k,w in enumerate(bank):
    l,h=combine(w)
    if negative is None:assert min(l)>0
    t0,t1=goal(query(k))
    # A norm lower bound by summing distances of the two enclosures
    magnitude=sum(max(0,r*B-v,u-s*B) for r,s,u,v in zip(t0,t1,l,h))
    errors.append((F(255*magnitude,2*B*S**2),k,min(h)))
    if negative is not None:continue
    if k:
        lo=point(query(k-1));hi=point(query(k))
        def endpoint(a,b):
            u,v=bounds(a,b)
            st=S*query(k-1)
            # query and step are dyadic, so st and span are integers
            span=S*133//2048
            left=max(0,int(axis(u)-st));right=min(span,int(axis(v)-st))
            assert 0<=left<=right<=span
            value=0
            for a0,a1,c0,c1,r,s in zip(L,H,l,h,prod(u),prod(v)):
                floor=a0*span+(c0-a0)*(left if c0>=a0 else right)
                ceil=a1*span+(c1-a1)*(right if c1>=a1 else left)
                value+=max(s*B*span-floor,ceil-r*B*span)
            return axis(u),axis(v),F(value,B*span*S**2)
        def step(a,b,start,end):
            nonlocal worst,cells
            margin=F(255,2)*(max(start[2],end[2])+F(end[1]-start[0],4*S))
            if margin<F(19,10):
                worst=max(worst,margin);cells+=1;return
            z=(a+b)//2
            assert a<z<b and lo[1]<z<hi[0]
            mid=endpoint(z,z)
            step(a,z,start,mid);step(z,b,mid,end)
        step(lo[0],hi[1],endpoint(*lo),endpoint(*hi))
    L,H=l,h
 if negative is not None:
    violation,k,_=max(errors)
    n=min(errors,key=lambda q:q[2])
    print('radius',R,'classes',C,'worst nodal error at least',float(violation),'at',query(k),'negative node',n[1] if n[2]<0 else 'not asserted')
    if 'error' in negative:assert violation>2
    if 'sign' in negative:assert n[2]<0
    return
 T=list(map(goal,[2,3,7,F(165,16)]))
 faces=[z[1:] for z in data('nearby_faces.csv') if z[0]==R]
 assert len(faces)==8
 bound=10**1000
 for vertex,signs in zip(faces,itertools.product([1],[-1,1],[-1,1],[-1,1])):
    assert len(vertex)==(R+1)**2 and max(map(abs,vertex))<=32767
    for s,(a,b) in zip(signs,T):
        bound=min(bound,sum(s*i*(u if s*i>=0 else v) for i,u,v in zip(vertex,a,b)))
 lb=F(255*bound,2*S**2*32767)
 assert lb>2
 print('radius',R,'classes',C,'cells',cells,'strictly positive; upper',float(worst),'three-coordinate lower',float(lb))
for r in (7,8):examine(r,4)
for r,c,f in [(6,4,'error'),(9,1,'error'),(10,4,'sign'),(11,4,'error sign')]:examine(r,c,f)
