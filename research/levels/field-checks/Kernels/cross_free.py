"""Second check of the free basis from Prior. Direct polynomial convolution in
homogeneous y coordinates. Uses neither a mesh nor a Lipschitz constant.
Run from this directory. All inequalities use integers."""
from positive import locate, X, power, J, multi, here, F
from itertools import combinations_with_replacement
import csv
if not __debug__: raise RuntimeError("Enable assertions")
def read(name):
    with (here.parent/'Transforms'/name).open() as f:return [list(map(int,z)) for z in csv.reader(f)]
A=read('orbit.csv');W=read('mix.csv');scale=2**92
pairs=list(combinations_with_replacement(J,2))
def orb(i,j):return sorted(set((a,b) for u,v in ((i,j),(j,i)) for a in (-u,u) for b in (-v,v)))
points=list(map(lambda t:orb(*t),pairs))
assert len(A)==4 and len(W)==129
assert all(len(r)==55 for r in A) and all(len(r)==4 for r in W)
assert sum(map(len,points))==361
V=[2+F(133*j,2048) for j in range(129)]
M=[]
for v,w in zip(V,W):
    weights=[sum(a*b for a,b in zip(w,col)) for col in zip(*A)]
    assert min(weights)>0 and sum(weights)==scale
    raw={(a,b):z*(8//len(o)) for z,o in zip(weights,points) for a,b in o}
    assert len(raw)==361
    for i in range(4):
        for j in range(4):
            assert sum(z for (a,b),z in raw.items() if a%4==i and b%4==j)==scale//2
    for d in (0,1):assert sum(z*key[d]**2 for key,z in raw.items())==v*8*scale
    M.append(weights)
def prod(x,y):
    ans=[0]*(len(x)+len(y)-1)
    for i,a in enumerate(x):
        for k,b in enumerate(y):ans[i+k]+=a*b
    return ans
def monomial(a,b,k,n):
    z=[1]
    for i in range(n):z=prod(z,[a,b] if i<k else [X,X])
    return z
def add(*p):return [sum(col) for col in zip(*p,strict=True)]
def mul(p,s):return [i*s for i in p]
def hom(a,b):
    cls=[min(i%4,(-i)%4) for i in J]
    z=[monomial(a,b,power[i],[8,10,4][cls[i]]) for i in J]
    d=[add(*(z[abs(i)] for i in range(-9,10) if i%4==j)) for j in range(3)]
    g=mul(prod(prod(d[0],d[1]),d[2]),4)
    comp=[prod(d[(k+1)%3],d[(k+2)%3]) for k in range(3)]
    p=[prod(z[i],comp[cls[i]]) for i in J]
    assert g==add(*(mul(p[i],multi[i]) for i in J)) and len(g)==23
    u=add(*(mul(p[i],multi[i]*i*i) for i in J))
    gg=prod(g,g)
    assert min(gg)>0
    return gg,prod(u,g),[mul(prod(p[i],p[j]),len(o)) for (i,j),o in zip(pairs,points)]
roots=[locate(v) for v in V]
worst=F(0)
for j in range(128):
    gg,ug,cols=hom(roots[j][0],roots[j+1][1])
    for g,u,vec in zip(gg,ug,zip(*cols,strict=True),strict=True):
        assert sum(vec)==g
        # Weight right is (2048(v-2)-133j)/133, v = ug/gg.
        r=2048*(u-2*g)-133*j*g;l=133*g-r
        num=sum(abs(l*x+r*y-133*scale*t) for x,y,t in zip(M[j],M[j+1],vec))
        worst=max(worst,F(255*num,2*133*scale*g))
assert worst<1
print('5760 exact controls. Uniform error below', (int(worst*10000000)+1)/1e7)
print('All nodal positivity, phase and moment identities pass.')
