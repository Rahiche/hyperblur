import numpy as np
from scipy.linalg import solve_banded
from scipy.optimize import linprog
def build(S,D,N):
 t=np.array([1])
 for i in range(N):t=np.convolve(t,np.ones(D,dtype=int))
 r=len(t)//2
 T=4*S
 RR=5*T
 c0=RR//D
 ns=np.arange(-c0-1,c0+2)*D
 def phi(j):return (t[np.clip(j+r,0,2*r)]/float(D**N))*(abs(j)<=r)
 x=np.arange(ns[0]-r-S*4,ns[-1]+r+1+S*4)
 g=np.exp(-.5*(x/T)**2)*(abs(x)<=RR);g/=g.sum()
 A=phi(x[:,None]-ns[None,:])
 C=A.T@A; y=np.linalg.solve(C,A.T@g);y/=y.sum()
 L1=np.abs(g-A@y).sum()
 j=np.arange(S)
 H=np.arange(-3,5)
 a=(j[:,None]/S-H[None,:])
 z=np.exp(.25*(a/4)**2)
 for k in H:
  z*=np.where(k==H,1,(j[:,None]/S-k)/np.where(k==H,1,H-k))
 z/=z.sum(axis=1,keepdims=True)
 f=z@np.stack([np.roll(A@y,i*S) for i in H])
 er=np.array([np.roll(g,i)-f[i] for i in j])
 print(T,D,N, L1*127.5, np.abs(er).sum(1).max()*127.5)
for T in [16,32,48,64,96]:
 for D in [2,4]:
  for N in [4,6,8]:build(T//4,D,N)
