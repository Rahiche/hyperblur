"""Optional numerical proposals. No imported proof code. Recheck the resulting CSV."""
import numpy as np, csv
from scipy.optimize import linprog
from itertools import product
from pathlib import Path
def mat(r):
 i=np.arange(-r,r+1);s=i*i
 def q(v):
  a,b=.0,1.
  for _ in range(60):
   t=(a+b)/2;p=t**s
   for j in range(4):
    z=i%4==j;p[z]/=4*p[z].sum()
   if p@s<v:a=t
   else:b=t
  return np.outer(p[r:],p[r:]).ravel()*np.outer([1]+r*[2],[1]+r*[2]).ravel()
 return np.stack([q(v) for v in (2,3,7,165/16)])
with Path(__file__).with_name('nearby_faces.csv').open('w') as f:
 w=csv.writer(f)
 for r in (7,8):
  A=mat(r);N=A.shape[1]
  for signs in product([1],[-1,1],[-1,1],[-1,1]):
   z=linprog(np.r_[np.zeros(N),-1],A_ub=np.c_[-A*np.array(signs)[:,None],np.ones(4)],b_ub=np.zeros(4),bounds=[(-1,1)]*N+[(0,None)])
   assert z.success
   w.writerow([r,*np.rint(z.x[:-1]*32767).astype(int)])
