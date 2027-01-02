from basic import *
def dual(A,s):
 n,m=A.shape
 # maximum minimum margin in the requested sign orthant
 res=linprog(np.r_[np.zeros(m),-1],A_ub=np.c_[-A*np.array(s)[:,None],np.ones(n)],b_ub=np.zeros(n),bounds=[(-1,1)]*m+[(0,1)])
 assert res.success
 return -res.fun,res.x[:-1]
if __name__=='__main__':
 for nodes in [np.array([2,3.375,5.75,165/16]),np.array([2,3.2,6.4,165/16]),np.array([2,3,7,165/16]),np.array([2,3.5,5.75,165/16])]:
  A=kernel(nodes)
  print(nodes, [round(127.5*dual(A,(1,)+s)[0],4) for s in itertools.product([-1,1],repeat=3)],flush=True)
