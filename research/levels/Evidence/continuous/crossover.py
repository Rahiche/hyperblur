"""Formal small-tolerance limit. Floating-point quadrature and LP, no certificate."""
import numpy as np
from laws import tangent,kernels,family,norm
from scipy.integrate import trapezoid
from scipy.optimize import linprog,brentq
from scipy.sparse import bmat,eye,csr_matrix,vstack
import csv
def density(H,D,p,r,c):
 i,j=np.triu_indices(r+1)
 mult=(1+(i>0))*(1+(j>0))*(1+(i!=j))*127.5
 A=csr_matrix(tangent(p,c,r)[i+r,j+r,:]*mult[:,None])
 B=H[i+r,j+r]*mult/8
 V=D[i+r,j+r]*mult/2
 k,l=A.shape
 # x at trial step. min max of four one-norms with a common tangent offset.
 cost=np.zeros(l+4*k+1);cost[-1]=1
 M=[]
 for j in range(4):
  for sign in (1,-1):
   M.append([sign*A]+[-eye(k) if q==j else None for q in range(4)]+[None])
  M.append([None]+[csr_matrix(np.ones((1,k))) if q==j else None for q in range(4)]+[csr_matrix([[-1.]])])
 M=bmat(M,format='csr')
 def solve(alpha):
  def objective(x,product):
   W=np.array([h*x*x*B+s*x*alpha*V for h in [0,1] for s in [-1,1]])
   if not product:return np.max(abs(W).sum(axis=1))-1
   rhs=np.column_stack([-W,W,np.zeros(4)]).ravel()
   res=linprog(cost,M,rhs,bounds=(None,None),method='highs')
   assert res.success,res.message
   return res.fun-1
  xmax=min((2/sum(abs(B)))**.5,1/(sum(abs(V))*alpha) if alpha else np.inf)
  return [1/brentq(objective,0,xmax*1.01,args=(prod,),xtol=1e-7) for prod in (False,True)]
 return solve
def profile(n,r=9,c=4):
 v=np.linspace(2,165/16,n)
 _,D,H=kernels(v,c,r)
 P=family(v,c,r)[0]
 kappas=[1,5,10,25,50,100,255,float('inf')]
 values=np.array([[op(1/k) for k in kappas] for op in (density(h,d,p,r,c) for h,d,p in zip(H,D,P))])
 for k,(ex,prod) in zip(kappas,trapezoid(values,v,axis=0)):
  yield [2*r+1,c,n,k,ex,prod,prod/ex]
if __name__=='__main__':
 with open('../results/crossover.csv','w') as f:
  w=csv.writer(f);w.writerow('support,classes,points,kappa,exact,product,ratio'.split(','))
  for n in [33,129]:
   for row in profile(n):print(row,flush=True);w.writerow(row);f.flush()
