"""Offline LP check. Nonseparable kernels, response at each node in a fixed 4D basis.
Uses scipy. This tests a stronger version of a simple four-dimensional upper bound.
"""
from comparisons import *
import scipy.sparse as sp
from scipy.optimize import linprog
def fit(E, n=129):
    # E stores positive query nodes. Fit mass-at-orbit variables for scalar responses, then
    # use piecewise linear interpolation between nonnegative combined kernel rows.
    v=np.linspace(a,b,n)
    t=kernels(v)*weights
    m=len(weights)
    W=E(v)
    # constrain phase masses and second moments of coefficient kernels
    orbits=[(i,j) for i in range(3) for j in range(i,3)]
    c=lambda i:min(i%4,4-i%4)
    A=np.array([[tuple(sorted((c(i),c(j))))==p for i,j in zip(ix,iy)] for p in orbits],dtype=float)
    C=np.vstack((A,moment/weights))
    B=np.linalg.lstsq(W,t@C.T,rcond=None)[0]
    assert np.max(abs(W@B-t@C.T))<1e-10
    I=sp.eye(n*m)
    H=sp.kron(W,sp.eye(m))
    G=sp.kron(sp.eye(n),np.ones((1,m)))
    D=sp.hstack((sp.kron(sp.eye(4),C),sp.csr_matrix((B.size,n*m+1))))
    # positive excess = negative excess when each row has same mass
    Z=sp.csr_matrix((n*m,1))
    lhs=sp.bmat([[H,-I,Z],[-H,None,Z],[None,G,-np.ones((n,1))]],format='csr')
    rhs=np.r_[t.ravel(),np.full(n*m,-1e-8),np.zeros(n)]
    result=linprog(np.r_[np.zeros(4*m+n*m),1.],lhs,rhs,D,B.ravel(),
            bounds=[(None,None)]*(4*m)+[(0,None)]*(n*m+1),
            options={'primal_feasibility_tolerance':1e-9,'dual_feasibility_tolerance':1e-9})
    assert result.success
    f=result.x[:4*m].reshape(4,m)/weights
    if name == '1 v log log2' and '--emit' in sys.argv:
        H=1<<44
        G=np.rint(f*weights*H).astype(np.int64)
        for i in range(6):
            cols=np.flatnonzero(A[i])
            G[:,cols[0]] += np.rint(H*B[:,i]).astype(np.int64)-G[:,cols].sum(axis=1)
        x=G*16
        diff=np.array([0,2*H,0,0])-G@(ix**2+iy**2)
        x[:,0]-=diff
        x[:,4]+=diff
        np.savetxt('orbit.csv',x,delimiter=',',fmt='%d')
        np.savetxt('mix.csv',np.rint(W*H).astype(np.int64),delimiter=',',fmt='%d')
        return np.array([result.fun*255])
    vp=np.linspace(a,b,8193)
    A=np.stack([np.interp(vp,v,c) for c in W.T],axis=1)@f
    return np.r_[result.fun*255,measure(A,kernels(vp),vp)]

for name,E in [('1 v log log2',lambda v:np.stack([v*0+1,v,np.log(v),np.log(v)**2],1)),
               ('1 v log inv',lambda v:np.stack([v*0+1,v,np.log(v),1/v],1)),
               ('1 v sqrt invsqrt',lambda v:np.stack([v*0+1,v,np.sqrt(v),1/np.sqrt(v)],1)),
               ('1 v inv inv2',lambda v:np.stack([v*0+1,v,1/v,1/v**2],1))]:
    print(name,fit(E),flush=True)
    if "--emit" in sys.argv:break
