"""Inspect candidate roundings with the exact same implementation as the speed pass."""
import sys
from pathlib import Path
import ctypes as ct
from measure import frame
from quality import oracle
import numpy as np
from compare_cpu import bind
import bench

def main(d,a,scene,w,h,s,m,save):
    runner=bench.Runner(d)
    x=frame(a,scene,w,h)
    y=np.empty_like(x)
    p=runner.create(w,h,s,m)
    assert p
    from time import perf_counter
    for i in range(3):
        t=perf_counter()
        runner.apply(p,x.ctypes.data,x.strides[0],y.ctypes.data,y.strides[0],None)
        print(round((perf_counter()-t)*1000,3),end=' ')
    counts=np.zeros(5,np.int32)
    runner.stats(p,counts.ctypes.data)
    print(counts,flush=True)
    data=np.zeros((counts[3]+1,7))
    if save:
        size=bind(runner.lib,'dump',ct.c_int,ct.c_void_p,ct.c_void_p)(p,data.ctypes.data)
        data=data[:size]
    runner.drop(p)
    tmp=d/f"ref-{scene}-{w}-{s}.npy"
    if not tmp.exists():np.save(tmp,oracle(x[:,:,:3],s))
    ref=np.load(tmp)
    diff=abs(y[:,:,:3]-ref)
    print(scene,m,s,diff.max(),(diff>.500000001).sum())
    if save:
        t=ref[data[:,1].astype(int),data[:,0].astype(int),data[:,2].astype(int)]
        for i in range(3,7):
            e=abs(data[:,i]-t)
            miss=abs(np.floor(data[:,i]+.5)-t)>.500000001
            print(i,1e6*np.quantile(e,[.5,.99,.999,1]),'miss',miss.sum(),'margin',1e6*np.max(abs(data[:,i][miss]%1-.5),initial=0.))
        print('bad',np.array(np.nonzero(diff>.500000001)).T[:5])
        np.save(d/f"data-{scene}-{s}.npy",np.column_stack([data,t]))
if __name__=='__main__':main(Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3],*map(int,sys.argv[4:]))
