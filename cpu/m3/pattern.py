# Adversarial texture from benchmarks/cpu/blur_cpu.cpp, repeated at period 128
from run import *
cv.setNumThreads(0)
n=768
y,x=np.indices((n,n))
i=(y//2)%16;j=(x//2)%16
phase=(x//32%4)*4+y//32%4
col=np.array([int(f'{k:04b}'[::-1],2)^(15 if k.bit_count()%2 else 0) for k in range(16)])[i]^phase
a=np.full((n,n,4),255,dtype=np.uint8)
a[:,:,:3]=(255*(col==j)).astype(np.uint8)[:,:,None]
fns,p=functions(n,n,[a])
for key in ['HB-sparse','HB-dense','cv-linear8','cv-linear16','cv-linear24','cv-area8','cv-area16','cv-area24','cv-stack295','vImage-3box','Pillow']:
 out=materialize(fns[key](0),n,n)
 data=out[256:512,256:512,0]
 print(key,data.min(),data.max(),np.mean(data))
destroy(p)
