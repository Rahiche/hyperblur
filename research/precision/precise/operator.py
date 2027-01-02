"""Theoretical coefficient and finite stencils, ideal arithmetic evaluated in FP64."""
import os
for env in ('OMP_NUM_THREADS','OPENBLAS_NUM_THREADS','VECLIB_MAXIMUM_THREADS'):os.environ[env]='1'
import sympy as S, numpy as np, csv, math
from scipy.sparse import csr_matrix
def theory():
 t,a=S.symbols('t a')
 c=sum(t**(8-2*k)*(a-S.Rational(1,2))**k/(S.factorial(k)*S.factorial(8-2*k)) for k in range(5))-a**4/24
 p=S.Poly(c**2,t)
 j=S.factor(sum(y*S.factorial2(i-1)/2**(i//2) for (i,),y in p.terms()))
 d=S.Poly(S.diff(j,a),a)
 assert d.count_roots(-S.oo,S.oo)==1
 assert d.count_roots(S.Rational(236782839687,10**12),S.Rational(236782839688,10**12))==1
 print('normalized squared error',j,'stationary brackets',d.intervals(eps=S.Rational(1,10**14)))
 print('real roots of J double prime',d.diff().count_roots(-S.oo,S.oo))
 for v in [0,.2,.236782839687907,.25,.50]: print(v,float(S.sqrt(j.subs(a,v))))
 return .236782839687907
def weights(h,s,alpha):
 u=np.arange(h)/h
 j=np.arange(-3,5)
 p=np.ones((h,8))
 for i,k in enumerate(j):
  for m in j:
   if m!=k:p[:,i]*=(u-m)/(k-m)
 p*=np.exp(alpha*((j-u[:,None])*h/s)**2)
 return p/p.sum(axis=1,keepdims=True)
def axis(n,s,alpha,vertical):
 h=int(s/4);r=math.ceil(5*s);q=(n+h-2)//h+9
 def rows(a,n):
  # a is a sequence of (positions, weights)
  A=np.zeros((len(a),n))
  for j,(idx,w) in enumerate(a):
   A[j]=np.bincount(idx.clip(0,n-1),weights=w,minlength=n)
  return A/A.sum(axis=1,keepdims=True)
 def gauss(width,positions,step=1):
  support=(r+.5)/step;radius=math.ceil(support-.5)
  x=np.arange(-radius,radius+1);w=np.exp(-.5*(x*step/s)**2)*np.minimum(1,support+.5-abs(x))
  return rows([(p+x,w) for p in positions],width)
 z=weights(h,s,alpha)
 P=rows([(k//h+np.arange(1,9),z[k%h]) for k in range(n)],q)
 if vertical:
  d=np.arange(1-4*h,4*h)
  proj=rows([((k-4)*h+d,z[d%h,3-d//h]) for k in range(q)],n)
  B=csr_matrix(gauss(q,np.arange(q),h))@proj
 else:B=gauss(n,(np.arange(q)-4)*h)
 A=csr_matrix(P)@B;K=gauss(n,np.arange(n))
 assert abs(A.sum(axis=1)-1).max()<1e-12
 return A,K
def bounds(w,h,s,a):
 X,G=axis(w,s,a,False);Y,H=axis(h,s,a,True)
 dx=127.5*abs(X-G).sum(axis=1);dy=127.5*abs(Y-H).sum(axis=1)
 x,y=dx.argmax(),dy.argmax()
 A=np.outer(Y[y],X[x]);B=np.outer(H[y],G[x]);low=127.5*abs(A-B).sum()
 high=dx[x]+dy[y]+dx[x]*dy[y]/127.5
 assert max(dx.max(),dy.max())-1e-9<=low<=high+1e-9
 return [w,h,s,a,x,y,dx[x],dy[y],low,high,abs(X).sum(axis=1).max(),abs(Y).sum(axis=1).max()]
if __name__=='__main__':
 opt=theory()
 with open('../results/operator.csv','w') as f:
  wr=csv.writer(f);wr.writerow('width,height,sigma,coefficient,x,y,Dx,Dy,witness,bound,norm_x,norm_y'.split(','))
  for w,h in [(1152,800),(255,193),(47,23)]:
   for s in (16,31.75,48,64,96):
    for a in (0,.2,opt,.25,.3,.5):wr.writerow(bounds(w,h,s,a))
