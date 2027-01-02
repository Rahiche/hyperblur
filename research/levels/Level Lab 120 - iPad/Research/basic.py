from optimize import *
from scipy.optimize import linprog
def positive(A,T,nodes=None,v=None,margin=0.0002):
 n,m=A.shape
 # Normalize positivity rowwise, allow guaranteed slack for quantization.
 norm=A.max(0)
 eq=np.r_[np.ones(n),np.zeros(m)][None,:];b=[1]
 if nodes is not None:eq=np.r_[eq,np.r_[nodes,np.zeros(m)][None,:]];b.append(v)
 res=linprog(np.r_[np.zeros(n),np.ones(m)],A_ub=np.vstack([np.c_[A.T,-np.eye(m)],np.c_[-A.T/norm[:,None],np.zeros((m,m))]]),b_ub=np.r_[T,np.full(m,-margin)],A_eq=eq,b_eq=b,bounds=[(-1.99,1.99)]*n+[(0,None)]*m)
 if not res.success:return np.inf,None
 u=res.x[:n]
 return abs(u@A-T).sum()*127.5,u
if __name__=='__main__':
 v=np.geomspace(2,165/16,43);t=kernel(v)
 for nodes in [np.array([2,3.375,5.75,165/16]),np.array([2,3.5,5.75,165/16]),np.array([2,3.5,5.5,165/16]),np.array([2,3.25,5.875,165/16])]:
  A=kernel(nodes)
  for k in (4,3):
   for m in [False,True]:
    e=np.array([min(positive(A[list(x)],y,nodes[list(x)] if m else None,z)[0] for x in itertools.combinations(range(4),k)) for y,z in zip(t[1:-1],v[1:-1])])
    print(nodes,k,m,round(max(e),4),v[1:-1][e.argmax()],flush=True)
