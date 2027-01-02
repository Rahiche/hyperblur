"""Integer verification of an extra lower bound for fixed symmetric product levels.
Only the candidate dual numbers and location choices use numerical optimization.
"""
import json,functools,itertools
from pathlib import Path
import numpy as np
from scipy.optimize import linprog
import check_counts as m
M=10;Q=m.Q;U=m.U;S=10**8
m.radius=9;m.c=4;m.E=510*19*Q;m.V=4096;m.xx=range(-9,10)
m.ref.cache_clear()
A=[[int(i%4==0),int(i%4==2),int(i%2==1),i*i] for i in range(M)]
def proposal(T,p):
 i,j=np.triu_indices(M);L=len(i)
 G=np.zeros((M,L));q=np.array(p)/Q
 G[i,np.arange(L)]=q[j];G[j,np.arange(L)]=q[i]
 B=np.c_[G,np.array(A),np.zeros(M)]
 D=np.c_[np.eye(L),np.zeros((L,4))]
 H=np.c_[np.r_[D,-D],-np.ones(2*L)]
 res=linprog(np.r_[np.zeros(L+4),1],H,np.zeros(2*L),B,np.array(T)@q,bounds=(None,None),method='highs')
 assert res.success
 cand=[int(round(z*S)) for z in res.x]
 J=[[0]*M for i in range(M)]
 for i0,j0,v in zip(i,j,cand):
  J[int(i0)][int(j0)]=J[int(j0)][int(i0)]=v
 return J,cand[L:L+4]
def bound(T,k0,k1):
 from math import isqrt
 p=[isqrt(k0[i*M+i]) for i in range(M)]
 assert m.prod(p)==k0
 J,z=proposal(T,p)
 assert all(J[i][j]==J[j][i] for i in range(M) for j in range(M))
 B=[[T[i][j]*S-J[i][j] for j in range(M)] for i in range(M)]
 rho=max(map(abs,itertools.chain.from_iterable(J)));d=max(map(abs,itertools.chain.from_iterable(B)))
 R=max(abs(sum(x*y for x,y in zip(B[i],p))-Q*sum(x*y for x,y in zip(A[i],z))) for i in range(M))
 # p0/Q marginal floor. Bound its L1 distance from any p over the interval.
 # L=(2*variation/255 + 19/Q), rounded upwards in units 1/Q.
 L=(2*(m.dist(k0,k1)+2*m.E)*Q+255*U-1)//(255*U)+19
 # upper in units 1/(S*255*Q): rho/S + 2R/(S Q) + d/S*(2L/Q + 2/255)
 num=rho*255*Q+2*R*255+d*(2*L*255+2*Q)
 den=S*255*Q
 return num,den,J,z
def check(a,b):
 _,v,f,line,mask=m.witness(a,b)
 T=[[1 if i*M+j in mask else -1 for j in range(M)] for i in range(M)]
 assert all(T[i][j]==T[j][i] for i in range(M) for j in range(M))
 certificates=[]
 # Need |change| <= .99 code or establish f-line >= .01 code pointwise.
 def test(l,u,k0,k1):
  y=f(k0);drift=m.dist(k0,k1)+4*m.E
  if l<=a or u>=b:
   margin=(b-a)*(y-drift)-max(line(l),line(u))
   if margin<0:return False
   if margin*100<(b-a)*U:
    num,den,J,z=bound(T,k0,k1)
    if num*100>99*den:return False
    certificates.append(dict(l=l,r=u,p0diag=[k0[i*M+i] for i in range(M)],p1diag=[k1[i*M+i] for i in range(M)],J=J,z=z,n=num,d=den))
  if l<=v<=u and (100*(y+drift)+199*U)*(b-a)>=100*min(line(l),line(u)):return False
  return True
 leaves=m.prove(test)
 print(leaves,len(certificates),max(z['n']/z['d'] for z in certificates),flush=True)
 return certificates
if __name__=='__main__':
 assert __debug__
 knots=json.load(open('certificates/rounding.json'))['knots']
 assert len(knots)==6 and knots[0]==m.start and knots[-1]==m.end and all(x<y for x,y in itertools.pairwise(knots))
 data=[check(a,b) for a,b in itertools.pairwise(knots)]
 Path('certificates/tangent-dual.json').write_text(json.dumps(data))
