"""Simple log-cubic interpolation with exact moment repair and entrywise positivity.
No LAPACK or LP fits. Floating-point screening only."""
from comparisons import *
from scipy.optimize import differential_evolution
def repair(v,N,pair,outer=False):
    A=kernels(N)
    W=lagrange(np.log(v),np.log(N))
    i,j=pair
    shift=(W@N-v)/(N[j]-N[i])
    W[:,i]+=shift
    W[:,j]-=shift
    R=W@A
    if outer:
        L=np.outer((b-v)/(b-a),A[0])+np.outer((v-a)/(b-a),A[-1])
    else:
        L=np.stack([np.interp(v,N,c) for c in A.T],axis=1)
    # convexly move to feasible pair mix just enough to repair the most negative entry
    w=(np.maximum(-R,0)/np.maximum(L-R,1.e-30)).max(axis=1)
    return R+(L-R)*w[:,None]
v=np.linspace(a,b,257)
t=kernels(v)
vp=np.linspace(a,b,8193)
tp=kernels(vp)
for outer in [True,False]:
    for i in range(4):
        for j in range(i+1,4):
            def fn(x):
                R=repair(v,np.r_[a,x,b],(i,j),outer)
                return measure(R,t,v)[0]
            fit=differential_evolution(fn,[(2.2,4.4),(4.5,9.5)],seed=19,popsize=6,tol=.00005,maxiter=30)
            for knots in (nodes,np.geomspace(a,b,4),np.r_[a,fit.x,b]):
                stats=measure(repair(vp,knots,(i,j),outer),tp,vp)
                print('outer',outer,(i,j),knots.round(6),np.array(stats),flush=True)
