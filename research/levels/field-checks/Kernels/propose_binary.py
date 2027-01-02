"""Optional. Regenerate the candidate binary patches by numerical MILP. No solver in checker."""
import numpy as np,csv
from scipy.optimize import linprog
from pathlib import Path
def kernel_y(y):
    # fold |offset| with symmetry multiplicities
    x=np.arange(10)
    e=x*x
    p=y[:,None]**((e-[0,1,4,1,0,1,4,1,0,1])//8)
    p[:,1:]*=2
    for i in (0,1,2):
        ii=(np.minimum(x%4,4-x%4)==i)
        p[:,ii]*=(.5 if i==1 else .25)/p[:,ii].sum(axis=1)[:,None]
    return (p[:,:,None]*p[:,None,:]).reshape(len(y),-1)
def inv(v):
    i=np.arange(10)**2
    l,h=0.,1.
    for _ in range(48):
        m=(l+h)/2
        p=kernel_y(np.array([m])).reshape(10,10).sum(axis=1)
        if p@i<v:l=m
        else:h=m
    return .5*(h+l)
def propose():
    cuts=[131/64,49/16,149/32,221/32,323/32]
    queries=[2,2.5,483/128,726/128,1069/128,165/16]
    print('y cuts',[inv(v) for v in cuts])
    cuts=[round(inv(v)*2**20)/2**20 for v in cuts]
    rows=[]
    for i,(v,l,h) in enumerate(zip(queries,[0,*cuts],[*cuts,100])):
        q=inv(v)
        y=np.r_[np.linspace(0.,l,36) if i else [],np.linspace(h,1.,36) if i!=5 else [],np.geomspace(1,100,16) if i!=5 else []]
        A=kernel_y(np.array([q]))-kernel_y(y)
        m=np.ones((10,10),dtype=int);m[1:]*=2;m[:,1:]*=2
        m=m.ravel()
        A=A*255/m[None,:]
        r=linprog(np.r_[np.zeros(100),-1],A_ub=np.c_[-A,np.ones(len(y))],b_ub=np.zeros(len(y)),bounds=[(0,i) for i in m]+[(0,None)],integrality=[1]*100+[0],options={"time_limit":4.0,"mip_rel_gap":0.001},method='highs')
        assert r.x is not None
        patch=np.rint(r.x[:100]).astype(int)
        print(i,v,l,h,-r.fun,min(A@patch),y[np.argmin(A@patch)],r.message[:26],flush=True)
        rows.append([int(128*v),int(l*2**20),int(h*2**20),*patch])
    with Path(__file__).with_name("binary.csv").open("w") as f:csv.writer(f).writerows(rows)
if __name__=='__main__':propose()
