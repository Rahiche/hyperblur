"""Filter comparison. Eight taps, matching phases and continuous Gaussian target.
Use an optional command argument indicating the local directory containing
the finite operator module (its filename is operator.py). No source is modified.
"""
import sys, math, runpy, os
sys.dont_write_bytecode = True
for env in ('OMP_NUM_THREADS','OPENBLAS_NUM_THREADS','VECLIB_MAXIMUM_THREADS'):os.environ[env]='1'
import mpmath as mp
import numpy as np
from functools import lru_cache
mp.mp.dps=100
@lru_cache(maxsize=None)
def trial(u,r,method):
    d = mp.matrix([j-u for j in range(-3,5)])
    b = mp.matrix([mp.exp(-r*r*e*e/4) for e in d])
    p = mp.matrix([z*z for z in b])
    z = mp.matrix([1]*8)
    G = mp.matrix([[mp.exp(-(r*r/4)*(e-f)**2) for e in d] for f in d])
    if method in ('gram','peak'):
        H = mp.matrix(10 if method=='peak' else 9)
        H[:8,:8] = G
        H[:8,8] = z
        H[8,:8] = z.T
        if method=='peak':
            H[:8,9] = p
            H[9,:8] = p.T
        w = mp.lu_solve(H,mp.matrix(list(b)+[1]*(H.rows-8)))[:8,:]
    else:
        L = mp.matrix([mp.fprod([f/(f-e) for f in d if e!=f]) for e in d])
        if method=='root':
            # Exact isolated peak by selecting a phase-dependent scalar.
            def delta(a):
                return mp.fsum([L[j]*mp.exp(a*r*r*d[j]**2)*(p[j]-1) for j in range(8)])
            a=mp.findroot(delta,(mp.mpf('.23'),mp.mpf('.26'))) if u else mp.mpf('.25')
            if abs(delta(a))>mp.mpf('1e-75'):raise ValueError(a)
        elif method=='taylor':
            a=mp.mpf('.25')-r*r*(mp.fsum(d)**2+mp.fdot(d,d))/640
        else:
            a = mp.mpf(method)
        w = mp.matrix([L[j]*mp.exp(a*r*r*d[j]**2) for j in range(8)])
        w = w/mp.fsum(w)
    assert abs(mp.fsum(w)-1)<mp.mpf('1e-70')
    peak = abs(mp.fdot(p,w)-1)
    ise = 1 - 2*mp.fdot(w,b) + mp.fdot(w,G*w)
    return w,peak,mp.sqrt(abs(ise))
def weights(h,s,a):
    return np.array([[float(z) for z in trial(mp.mpf(k)/h,mp.mpf(h)/s,a)[0]] for k in range(h)])
if __name__=='__main__':
    alphas=('0','0.236782839687907','0.25','gram','peak','root','taylor')
    for u in (mp.mpf('.5'), mp.mpf('.25')):
        for r in (mp.mpf('.25'),mp.mpf('0.015625')):
            print('fixed phase',u,'spacing',r)
            print('method abs_peak_error sqrt(ISE/sqrt(pi)) sqrt(ISE/ISE(.25))')
            for a in alphas:
                w,p,e=trial(u,r,a)
                print(a,mp.nstr(p,9),mp.nstr(e,9),mp.nstr(e/trial(u,r,'0.25')[2],8))
    if len(sys.argv)>1:
        op=runpy.run_path(os.path.join(sys.argv[1],'operator.py'))
        op['axis'].__globals__['weights']=weights
        print('sigma method Dx Dy witness upper, all microcodes')
        for s in (16,31.75,48,64,96):
            for a in alphas:
                b=op['bounds'](1152,800,s,a)
                print(s,a,*[round(z*1e6,5) for z in b[6:10]])
