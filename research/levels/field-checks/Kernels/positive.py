"""Independent interval check of six vs four. Python 3.10+ standard library.
The MILP proposing binary.csv plays no role in the proof. All decisions are integral.
"""
import csv
from functools import lru_cache
from fractions import Fraction as F
from pathlib import Path
if not __debug__:raise RuntimeError('Enable assertions')
here=Path(__file__).resolve().parent
X=2**52;Q=2**75
# y=t^8. Powers after cancellation of the lowest exponent for each residue.
J=range(10)
multi=[1]+[2]*9
power=[0,0,0,1,2,3,4,6,8,10]
classes=[[abs(j) for j in range(-9,10) if j%4==c] for c in range(4)]
assert all(power[abs(j)]*8==j*j-min(a*a for a in classes[j%4]) for j in range(-9,10))
def raw(u,inv=False):
    # u/X is y or its reciprocal. Reverse the exponents within each class in the latter case.
    e=power if not inv else [max(power[a] for a in classes[i%4])-power[i] for i in J]
    p=[u**j*X**(10-j) for j in e]
    d=[4*sum(p[k] for k in c) for c in classes]
    assert min(d)>0 and d[1]==d[3]
    return p,d
def ceildiv(a,b):return -((-a)//b)
def bounds(l,h,inv=False):
    assert 0<=l<=h<=X
    a,b=raw(l,inv);c,d=raw(h,inv)
    # entries for individual signed offsets are equal on reflection
    return [Q*a[i]//d[i%4] for i in J],[ceildiv(Q*c[i],b[i%4]) for i in J]
def moment(p):return sum(m*i*i*a for i,(m,a) in enumerate(zip(multi,p)))
def locate(v):
    v=F(v)
    def cmp(u):
        n,d=raw(u)
        return sum(F(m*i*i*n[i],d[i%4]) for i,m in enumerate(multi))<=v
    l,h=0,X
    assert cmp(l) and not cmp(h)
    while h-l>1:
        m=(l+h)//2
        if cmp(m):l=m
        else:h=m
    return l,h
def response(p,pixels):
    return 255*sum(p[i]*p[j]*k for (i,j),k in pixels)
def masks():
    with (here/'binary.csv').open() as f: rows=[list(map(int,r)) for r in csv.reader(f)]
    assert len(rows)==6
    last=0
    for n,(v,l,h,*counts) in enumerate(rows):
        assert last==l<h and len(counts)==100
        last=h
        a,b=locate(F(v,128))
        assert 2*128<=v<=1320
        l=l*(X//2**20);h=h*(X//2**20)
        assert l<a<b<h
        pixels=[]
        for k,num in enumerate(counts):
            i,j=divmod(k,10)
            assert 0<=num<=multi[i]*multi[j]
            if num:pixels.append(((i,j),num))
        lo=response(bounds(a,b)[0],pixels)
        def prove(left,right,inv=False):
            upper=response(bounds(left,right,inv)[1],pixels)
            delta=lo-upper
            # Require a conservative gap above 2.05.
            if delta*20>41*Q**2:return (1,delta)
            mid=(left+right)//2
            assert left<mid<right
            a,b=prove(left,mid,inv);c,d=prove(mid,right,inv)
            return a+c,min(b,d)
        parts=[]
        if n:parts.append(prove(0,l))
        if n!=5:
            parts.extend([prove(h,X),prove(0,X,True)])
        print('patch',n+1,'target',F(v,128),'white count',sum(counts),'cells',sum(i for i,j in parts),'gap >',min(j for i,j in parts)*100000//Q**2/100000,flush=True)
def six():
    # The six real-interpolation anchors from the precursor's rounding experiment.
    labels=[F(s) for s in ('48','55.7961','65.3266','76.1077','88.7834','104')]
    D=2**57
    knots=[int((s*s/1024-F(1,4))*D) for s in labels]
    assert knots[0]==2*D and knots[-1]==165*D//16 and Q%D==0
    spans=[locate(F(v,D)) for v in knots]
    def k(p):return [multi[i]*multi[j]*p[i]*p[j] for i in J for j in J]
    def product(pair):return tuple(map(k,pair))
    bank=[product(bounds(*z)) for z in spans]
    cells=0;worst=0
    for j,(x,y) in enumerate(zip(knots,knots[1:])):
        start=x*(Q//D);end=y*(Q//D)
        l,h=spans[j][0],spans[j+1][1]
        (al,ah),(bl,bh)=bank[j:j+2]
        def point(l,h):
            p=bounds(l,h)
            u,v=map(moment,p)
            kl,kh=product(p)
            # clamp the extrapolated mixture at the outermost brackets. We only
            # interpolate on [v_j,v_{j+1}], for which the mixture is affine.
            a=max(0,min(Q,(u-start)*Q//(end-start)))
            b=max(0,min(Q,ceildiv((v-start)*Q,end-start)))
            val=0
            for f,g,i,m,r,s in zip(al,ah,bl,bh,kl,kh):
                low=f*Q+(i-f)*(a if i>=f else b)
                high=g*Q+(m-g)*(b if m>=g else a)
                val+=max(high-Q*r,Q*s-low)
            return u,v,val
        # Make the two outer intervals represent the true endpoints. Internal
        # midpoints are rational parameters entirely inside the knot interval.
        def check(l,h,left,right):
            nonlocal cells,worst
            # 127.5*(max L1 residual + maximum variance gap/4).
            num=255*(4*max(left[2],right[2])+(right[1]-left[0])*Q**2)
            if num<16*Q**3:
                cells+=1;worst=max(worst,num);return
            m=(l+h)//2
            assert spans[j][1]<m<spans[j+1][0] and l<m<h
            p=point(m,m)
            check(l,m,left,p);check(m,h,p,right)
        check(l,h,point(*spans[j]),point(*spans[j+1]))
    print('six-level convex upper, cells',cells,'bound',float(F(worst,8*Q**3)),'< 2')
def not_tp():
    # A pair of columns whose ratio has a strict interior peak.
    rel=[]
    for v in (2,3,F(165,16)):
        l,h=bounds(*locate(v))
        rel.append((F(l[4]**2,h[3]*h[5]),F(h[4]**2,l[3]*l[5])))
    assert rel[1][0]>max(rel[0][1],rel[2][1])
    print('K(4,4)/K(3,5) at 2,3,165/16',[(float(l),float(h)) for l,h in rel])
if __name__=='__main__':masks();not_tp();six()
