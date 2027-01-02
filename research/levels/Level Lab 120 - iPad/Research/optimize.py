import numpy as np, fields as f
from scipy.optimize import linprog
import itertools
def kernel(v):
 a=f.kernels(v,r=9).reshape(len(v),19,19)[:,9:,9:]
 w=np.array([1]+[2]*9)
 return (a*w[:,None]*w[None,:]).reshape(len(v),-1)
def fit(A,T,pos=True):
 # Optimize the total variation. Positive excess alone has same mass as negative.
 n,m=A.shape
 one=np.ones(n)
 res=linprog(np.r_[np.zeros(n),np.ones(m)],A_ub=np.vstack([np.c_[A.T,-np.eye(m)],np.c_[-A.T/A.max(0)[:,None],np.zeros((m,m))]]) if pos else np.c_[A.T,-np.eye(m)],b_ub=np.r_[T,np.zeros(m)] if pos else T,A_eq=np.r_[one,np.zeros(m)][None,:],b_eq=[1],bounds=[(-2,2)]*n+[(0,None)]*m)
 assert res.success
 u=res.x[:n]
 return abs(u@A-T).sum()*127.5,u
if __name__=='__main__':
 v=np.geomspace(2,165/16,71);t=kernel(v)
 for nodes in [f.logs(4), f.logv(4),np.array([2,3,5.4,165/16]),np.array([2,3.8,6.9,165/16]),f.logs(5)]:
  A=kernel(nodes)
  for pos in (False,True):
   e=np.array([fit(A,y,pos)[0] for y in t])
   print(nodes.round(2),pos,round(max(e),4), 'at',v[e.argmax()].round(3), 'peaks',[(round(v[i],2).item(),round(e[i],3).item()) for i in range(1,len(v)-1) if e[i]>max(e[i-1],e[i+1])],flush=True)
