"""Integer verifier, standard library. Assumes the stated Lipschitz lemma in the report.
No LP or transcendental function identities are needed for the proof.
"""
import csv
from itertools import combinations_with_replacement
from fractions import Fraction
from pathlib import Path
assert __debug__
def read(name):
    with Path(__file__).with_name(name+'.csv').open() as f:
        return [list(map(int,row)) for row in csv.reader(f)]
C=read('orbit')
W=read('mix')
pairs=list(combinations_with_replacement(range(10),2))
assert len(C)==4 and all(len(r)==55 for r in C)
assert len(W)==129 and all(len(r)==4 for r in W)
U=2**60
L=2**92 # orbit denominators 2^48 times decoder denominators 2^44
def mult(i,j):return (1+(i!=0))*(1+(j!=0))*(1+(abs(i)!=abs(j)))
mapidx={(i,j):pairs.index(tuple(sorted((abs(i),abs(j))))) for i in range(-9,10) for j in range(-9,10)}
T=[]
for k,row in enumerate(W):
    mass=[sum(a*b for a,b in zip(row,co)) for co in zip(*C)]
    assert min(mass)>0 and sum(mass)==L
    # Verify per-pixel positivity, the sixteen phase constraints, and both axis moments.
    grid={(i,j):u*8//mult(i,j) for (i,j),p in mapidx.items() for u in [mass[p]]}
    for r in range(4):
        for s in range(4):
            assert sum(n for (i,j),n in grid.items() if i%4==r and j%4==s)==L//2
    for t in [0,1]:
        assert sum(n*coord[t]**2 for coord,n in grid.items())==(2*2048+133*k)*(8*L//2048)
    T.append(mass)
K=16384
D=K//128
den=16*K
def target(n):
    # Floating point locates a dyadic candidate only, then all checks use integers.
    lo,hi=0.4,1.
    def variance(x):
        w=[x**(i*i) for i in range(-9,10)]
        return sum(sum(w[j]*(j-9)**2 for j in range(i,19,4))/sum(w[i::4]) for i in range(4))/4
    for _ in range(45):
        x=(lo+hi)/2
        if variance(x)*den<n:lo=x
        else:hi=x
    c,h=x.as_integer_ratio()
    assert c>0 and h>0
    z=[c**(i*i)*h**(81-i*i) for i in range(-9,10)]
    p=[U*z[j]//(4*sum(z[j%4::4])) for j in range(19)]
    assert p==p[::-1]
    err=abs(sum((i-9)**2*u for i,u in enumerate(p))-n*(U//den))+19*81
    assert err<2**26
    return [p[9+i]*p[9+j]*mult(i,j) for i,j in pairs]
peak=0
for m in range(K+1):
    k=min(127,m//D)
    r=m-k*D
    t=target(2*den+133*m)
    err=sum(abs(((D-r)*u+r*w)*U**2-q*D*L) for u,w,q in zip(T[k],T[k+1],t))
    peak=max(peak,err)
mesh=Fraction(peak,D*L*U**2)
bound=Fraction(255,2)*(mesh+Fraction(1,2**35)+Fraction(38,U)+Fraction(133,4*den))
print('Grid maximum below', float(Fraction(255,2)*(mesh+Fraction(1,2**34))))
print('Continuum certificate',float(bound))
print('Minimum orbit mass',min(map(min,T))/L)
assert bound<Fraction(990163,10**6)<1
