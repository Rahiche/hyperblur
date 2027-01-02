"""Control for Table 4. Signed interpolation, one rounded local parameter,
without the two-level / variance-linear restrictions. Error numbers only sample
the continuum and count ideal grid responses before packing.
"""
import numpy as np
def kernels(v,c=4,r=11):
    T=np.arange(-r,r+1)**2
    g=(np.arange(-r,r+1)%c)[None,:] == np.arange(c)[:,None]
    low=np.full_like(v,-1.);high=np.zeros_like(v)
    for _ in range(66):
        a=(high+low)/2
        p=np.exp(a[:,None]*T)
        p=p/(c*((p@g.T)@g))
        low,high=np.where(p@T<v,a,low),np.where(p@T<v,high,a)
    assert np.max(abs(p@T-v))<1.e-10
    return (p[:,:,None]*p[:,None,:]).reshape(len(v),-1)
def evaluate(n, rule, nodes, v, target, quantized):
    q=nodes(n)
    i=np.clip(np.searchsorted(q,v)-1,0,n-2)
    t=(v-q[i])/(q[i+1]-q[i])
    if quantized:t=np.rint(t*255)/255
    vz=q[i]+t*(q[i+1]-q[i])
    w=rule(vz,q)
    assert np.max(abs(np.sum(w,axis=1)-1))<1.e-12
    result=w@kernels(q)
    err=127.5*abs(result-target).sum(axis=1)
    return err.max(),np.sqrt((err**2).mean()),result.min(),np.max(abs(w).sum(axis=1))
def lagrange(x,q):
    return np.stack([np.prod((x[:,None]-np.delete(q,j))/(q[j]-np.delete(q,j)),axis=1) for j in range(len(q))],axis=1)
def lin(x,q):
    return np.stack([np.interp(x,q,v) for v in np.eye(len(q))],axis=1)
def vpoly(x,q):return lagrange(x,q)
def logpoly(x,q):return lagrange(np.log(x),np.log(q))
def spoly(x,q):return lagrange(np.sqrt(x+.25),np.sqrt(q+.25))
def signedmoment(x,q):
    def basis(t):
        return np.column_stack([t]+[np.log(t)**j for j in range(len(q)-1)])
    w=np.linalg.solve(basis(q).T,basis(x).T).T
    assert np.max(abs(w@q-x))<1.e-12
    return w
def logv(n):return np.geomspace(2,165/16,n)
def logs(n):return (np.geomspace(48,104,n)/32)**2-.25
def cheb(n):return 2*(165/32)**((1-np.cos(np.linspace(0,np.pi,n)))/2)
if __name__=='__main__':
    print('sampled 2001 equally spaced sigma, four classes, radius 11')
    v=(np.linspace(48,104,2001)/32)**2-.25
    target=kernels(v)
    print('fields basis knots quantized peak rms minEntry maxAbsSumWeights')
    for n in (3,4,5):
        for formula,nodes in [(lin,logs),(vpoly,logs),(spoly,logs),(logpoly,logs),(logpoly,logv),(logpoly,cheb),(signedmoment,logs)]:
            for quant in (False,True):
                print(n,formula.__name__,nodes.__name__,int(quant),*['%.9g'%f for f in evaluate(n,formula,nodes,v,target,quant)])
