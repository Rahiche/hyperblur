from fractions import Fraction as F
from math import factorial, prod
import sympy as S
import mpmath as m
m.mp.dps=80
nodes=list(range(-3,5))
j=S.Symbol("j")
u=S.Symbol("u")
a=S.Symbol("a")
x=S.Symbol("x")
s=S.Symbol("s")
d=[j-u for j in nodes]
L=[prod((u-k)/(j-k) for k in nodes if j!=k) for j in nodes]
mom=[S.expand(sum(w*b**k for w,b in zip(L,d))) for k in range(11)]
assert mom[:8]==[1]+[0]*7
assert S.expand(mom[8]+prod(d))==0
assert S.expand(mom[10]-mom[8]*(sum(d)**2+sum(b*b for b in d))/2)==0
print('moments', [S.factor(y) for y in mom])
# Gram matrix integral squared error. F(s)=1-2 w.T g +w.T K w. g_i=exp(-s d_i²/4), K_ij=exp(-s(i-j)²/4), s=r².
# S(a)^2 F built from unnormalized weights. Coefficient s^n no lower terms than n=8, choose u=1/2.
v=[X.subs(u,S.Rational(1,2)) for X in d]
b=[X.subs(u,S.Rational(1,2)) for X in L]
for n in range(9):
 q=S.expand(sum(bi*bj*( (a*(i*i+j*j))**n -2*(a*(i*i+j*j)-i*i/4)**n + (a*(i*i+j*j)-(i-j)**2/4)**n ) for i,bi in zip(v,b) for j,bj in zip(v,b))/factorial(n))
 if n<8:assert q==0
P=S.expand(q*1321205760/mom[8].subs(u,S.Rational(1,2))**2)
print('P',P)
print('P prime endpoint signs',[S.sign(P.diff(a).subs(a,S.Rational(i,10**12))) for i in [236782839687,236782839688]])
print('P second shifted',S.expand(P.diff(a,2).subs(a,x+S.Rational(1,4))))
print('root',S.nroots(P.diff(a),n=24))
print('lower bound S',1-43.06640625*m.exp(.5)*sum((m.mpf(1)/32)**k * (m.mpf(1)/4)**(8-2*k)/(factorial(k)*factorial(8-2*k)) for k in range(5)))
def run(phase,r):
 ds=[j-phase for j in nodes]
 Li=[m.fprod((phase-k)/(j-k) for k in nodes if j!=k) for j in nodes]
 def weights(a):
  w=[li*m.exp(a*(r*di)**2) for li,di in zip(Li,ds)]
  return [q/sum(w) for q in w]
 def peak(a):return sum(w*m.exp(-(r*d)**2/2) for w,d in zip(weights(a),ds))-1
 def F(a):
  w=weights(a)
  return 1-2*sum(y*m.exp(-(r*d)**2/4) for y,d in zip(w,ds))+sum(y*z*m.exp(-(r*(i-j))**2/4) for i,y in zip(ds,w) for j,z in zip(ds,w))
 amin=m.findroot(lambda a:m.diff(F,a),(.2,.27))
 apeak=m.findroot(peak,(.23,.27))
 print('phase',float(phase),'r',float(r),'exact peak root',float(apeak),'finite J local min',float(amin),'F(1/4)^.5/F(min)^.5',float(m.sqrt(F(.25)/F(amin))))
 return peak
for phase in [m.mpf('.5'),m.mpf('.25')]:
 for r in [m.mpf(1)/4,m.mpf(7)/m.mpf('31.75'),m.mpf(1)/32,m.mpf(1)/64]:
  peak=run(phase,r)
  if phase==.5 and r==m.mpf(1)/32:peaks=[peak(z) for z in [0,.2,.25,.50]]
  if phase==.5 and r==m.mpf(1)/64:print([float(m.log(peaks[i]/peak(z),2)) for i,z in enumerate([0,.2,.25,.50])])
