import sys,ast,importlib
sys.path.insert(0,'benchmarks/weave')
from search import pattern
from PIL import Image
import numpy as np
from report import reference
import scipy.ndimage as nd
t=importlib.import_module('try')
top=[(line.split()[0],ast.literal_eval(line[line.index('('):])) for line in open('build/weave/search2.log').readlines()[-12:]]
for name in ['tokyo_neon','alpine_golden','orbit','drift','tide']:
    src=np.asarray(Image.open('build/weave/first/'+name+'.png').convert('RGB'))
    h,w,c=src.shape
    y,x=np.mgrid[-6:(h+31)//32+6,-6:(w+31)//32+6]
    xy=(np.mgrid[:h:4,:w:4]+.5)/32
    ref=reference(src,64)[::4,::4]
    print(name,flush=True)
    for n,args in top:
        u,v=pattern(args)
        g=t.blur(src,(x[:,:,None]*32+2*u[y%4,x%8],y[:,:,None]*32+2*v[y%4,x%8]),t.weights())
        result=np.stack([nd.map_coordinates(g[:,:,i],xy,order=1) for i in range(c)],axis=-1)
        err=result-ref
        print('%s %.2f/%.1f'%(n,np.mean(err**2)**.5,abs(err).max()),end=' ',flush=True)
    print()
