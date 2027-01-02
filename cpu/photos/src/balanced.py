"""Fixed fine-grid controls. Native byte conversion before Blender, and direct project pipeline."""
from shared import *
import contest
lib=ct.CDLL('./convert.so')
normalize=bind(lib,'normalize4',None,V,V,I)
project=bind(lib,'original',None,V,V,V)
make=bind(lib,'make_target',V,I,I)
original_run=contest.run
pipeline=None
def faster_norm(a):
 normalize(a.ctypes.data,contest.fin.ctypes.data,W*H*4)
 return contest.fin
def extra_run(src,mode,s,name):
 global pipeline
 if name!='o':return original_run(src,mode,s,name)
 assert s==64 and mode=='u8'
 if pipeline is None:pipeline=make(W,H)
 before=contest.tick()
 project(pipeline,src.ctypes.data,contest.uout.ctypes.data)
 ms=(contest.tick()-before)/1e6
 return contest.uout,(ms,0,ms,0)
contest.norm=faster_norm;contest.run=extra_run
if __name__=='__main__':
 contest.arrays()
 a=np.arange(H*W*4,dtype=np.uint8).reshape(H,W,4)
 assert np.array_equal(a.astype(np.float32)/255,faster_norm(a))
 spec={'u8':{},'jpeg':{}}
 for s in sigmas:
  t=str(contest.base[s]//2)
  spec['u8'][str(s)]=['b','q'+t,'f'+t]+(['o','h32'] if s==64 else [])
  spec['jpeg'][str(s)]=['b1','q1.'+t,'f1.'+t]
 contest.bench('balanced',spec,list(range(30,330,5)),3)
