"""Floating point controls for the 19-tap baseline. Run with Python 3 + numpy.
To include the baseline’s bank, pass a path to its bank.csv as the first argument.
The spectral methods and Hermite formulas are adaptations, not benchmark replicas.
"""
from itertools import combinations_with_replacement
from math import sqrt
import sys, csv
import numpy as np
a,b = 2., 165/16
nodes = np.array([a, 13/4, 11/2, b])
I = np.arange(-9,10)
J = I**2
S = np.array([(I%4==i).astype(float) for i in range(4)])
ix,iy=np.array(list(combinations_with_replacement(range(10),2))).T
weights = (1+(ix>0).astype(float))*(1+(iy>0).astype(float))*(1+(ix!=iy).astype(float))
assert weights.sum()==361
moment = weights*(ix**2+iy**2)/2

def kernels(v,der=False):
    # Direct inversion in the natural parameter log t.
    v=np.atleast_1d(v)
    lo,hi = np.full_like(v,-2.,dtype=float),np.zeros_like(v,dtype=float)
    for _ in range(54):
        lam=(lo+hi)/2
        w=np.exp(lam[:,None]*J)
        p=w/(4*(w@S.T)[:,I%4])
        vv=p@J
        lo,hi=np.where(vv<v,lam,lo),np.where(vv<v,hi,lam)
    assert abs(vv-v).max()<1e-11
    q=p[:,9:]
    K=q[:,ix]*q[:,iy]
    if not der:return K
    dp=p*(J-4*((p*J)@S.T)[:,I%4])
    dq=(dp/(dp@J)[:,None])[:,9:]
    return K,dq[:,ix]*q[:,iy]+q[:,ix]*dq[:,iy]

def lagrange(x,xs):
    u=np.ones((len(x),len(xs)))
    for i,r in enumerate(xs):
        for j,s in enumerate(xs):
            if i!=j:u[:,i]*=(x-s)/(r-s)
    return u

def hermite(v,knots,degree):
    K,D=kernels(knots,True)
    X=knots**degree
    dx=X[1]-X[0]
    h=((v**degree-X[0])/dx)[:,None]
    D=D*(dx/degree*knots**(1-degree))[:,None]
    return ((1-h)**2*(1+2*h)*K[0]+h**2*(3-2*h)*K[1]
            +h*(1-h)**2*D[0]-h**2*(1-h)*D[1])

def measure(R,T,v):
    res=R-T
    dm=res@weights
    # For nonzero residual mass the exact maximum uses the larger signed lobe.
    e=127.5*(abs(res)@weights+abs(dm))
    i=e.argmax()
    return e[i],v[i],np.min(R),np.max(abs(dm)),np.max(abs(res@moment)),np.max(np.maximum(-R,0)@weights)

def run(path=None):
    v=np.linspace(a,b,8193)
    T=kernels(v)
    wr=csv.writer(sys.stdout,lineterminator='\n')
    wr.writerow(['method','peak_code','at_v','min_entry','max_mass_error','max_moment_error','max_neg_mass'])
    def emit(name,R):
        wr.writerow([name]+[f'{x:.9g}' for x in measure(R,T,v)])
    if path:
        W=np.loadtxt(path,delimiter=',')/2**22
        L=np.linspace(a,b,len(W))
        M=np.stack([np.interp(v,L,col) for col in W.T],axis=1)
        emit('baseline',M@kernels(nodes))
    for name,pwr in [('v',1.),('sigma',.5)]:
        emit('Hermite '+name,hermite(v,np.array([a,b]),pwr))
    U=np.linspace(0,1,4)
    for name,f,g in [('v',lambda x:x,lambda x:x),('sigma',np.sqrt,np.square),('log-v',np.log,np.exp),('inv-v',lambda x:1/x,lambda x:1/x)]:
        for group,N in [('baseline nodes',nodes),('uniform',g(f(a)+(f(b)-f(a))*U)),('Lobatto',g(f(a)+(f(b)-f(a))*(1-np.cos(np.pi*U))/2))]:
            emit('cubic '+name+' '+group,lagrange(f(v),f(N))@kernels(N))
        if name=='inv-v':continue
        # Cubic regression and rank-4 truncated SVD on 2049 uniformly sampled training queries.
        x=np.linspace(f(a),f(b),2049)
        A=kernels(g(x))
        scale=lambda t: np.vander(2*(t-f(a))/(f(b)-f(a))-1,4)
        emit('cubic LS '+name,scale(f(v))@np.linalg.lstsq(scale(x),A,rcond=None)[0])
        for k in [0,1,2]:
            # Remove a baseline with exact mass (mean) or exact mass + variance (line).
            if k:
                base=lambda t: np.vander((t-a)/(b-a),k)
                C=np.linalg.lstsq(base(g(x)),A,rcond=None)[0]
                A0,T0=base(g(x))@C,base(v)@C
            else:A0,T0=0.,0.
            _,_,V=np.linalg.svd((A-A0)*np.sqrt(weights),full_matrices=False)
            F=V[:4-k]
            emit(['SVD','mean+3','line+2'][k]+' '+name,T0+((T-T0)*np.sqrt(weights))@F.T@F/np.sqrt(weights))
if __name__=='__main__':run(*sys.argv[1:])
