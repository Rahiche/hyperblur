from test import *
init(160,128)
v=np.random.default_rng(234).integers(0,256,(128,160,4),dtype=np.uint8)
inputs=prepare(v);k=plans(160,128,16.0);ref,_=reference(v,16.)
for n in names:
 t,a=call(inputs,k,16.,n);print(n,round(t/1e6,2),quality(a,ref)[3:5],flush=True)
close(k)
