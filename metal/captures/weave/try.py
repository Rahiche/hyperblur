import numpy as np,sys
from scipy.special import softmax
from scipy.optimize import brentq
from scipy.signal import fftconvolve
import scipy.ndimage as nd
sys.path.insert(0,'benchmarks/scale')
from sparse_motion import sources
def weights(r=6,sigma=64,step=32):
    a=np.arange(.5,r)
    t=(sigma/step)**2-.25
    def f(l):
        v=softmax(-l*a*a)
        return v
    v=f(brentq(lambda l: f(l)@(a*a)-t,0,1))
    return np.r_[v[::-1],v]*.5

def sample(x,y,mode):
    u=np.arange(8)
    # Each 4x4 stratum: row and column split by complements.
    # scramble column pair i and row pair j independently
    def hash(a,b):
        v=(a*37+b*53+123)%251
        return (v*v+117)%251
    def parity(a):
        return (a%2+a//2%2+a//4%2)%2
    def part(a):
        # anti symmetric, negate the second member of each pair
        return (u%2 + (hash(a,22)//2**(u//2))%2)%2
    if mode=='dense':
        return np.arange(256)%16,np.arange(256)//16
    if mode=='minimax':
        return (np.array([0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7])[4*(x%4)+y%4]^np.array([6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0]),np.arange(16))
    if mode=='four':
        u=np.arange(4)
        k=hash(x,y)
        v=(np.array([1,3,0,2])+k)%4
        return 4*u+((u%2*3+(1-2*(u%2))*y+hash(x,21))%4),4*v+((v%2*3+(1-2*(v%2))*x+hash(y,19))%4)
    s=hash(x,y)%8
    i,j=u,np.array([1,5,3,7,0,4,2,6])^s
    if mode=='fixed': return 2*i+(parity(i)+y)%2, 2*j+(parity(j)+x)%2
    if mode=='eight': return 2*i+(part(x)+y)%2, 2*j+(np.take_along_axis(part(y)+0*x,j,-1)+x)%2
    if mode=='dual':
        a,b=sample(x,y,'eight')
        i,j=u,np.array([1,5,3,7,0,4,2,6])^(s^5)
        return np.concatenate([a,2*i+(part(x)+y+1)%2],-1),np.concatenate([b,2*j+(np.take_along_axis(part(y)+0*x,j,-1)+x+1)%2],-1)
def grid(w,h,mode,r=6,step=32):
    y,x=np.mgrid[-r:(h+step-1)//step+r,-r:(w+step-1)//step+r][:,:,:,None]
    i,j=sample(x,y,mode)
    return x*step+2*i,y*step+2*j
def blur(img,xy,weights):
    h,w=img.shape[:2]
    x,y=xy
    g=sum(img[(y+j).clip(0,h-1),(x+i).clip(0,w-1)].mean(axis=2) for i in range(2) for j in range(2))/4
    return fftconvolve(g, np.outer(weights,weights)[:,:,None],mode='valid',axes=(0,1))

def ref(img,sigma=64):
    a=np.arange(-4*sigma,4*sigma+1)
    v=softmax(-.5*(a/sigma)**2)
    for k in range(2):
        pad=[(0,0)]*3
        pad[k]=(4*sigma,4*sigma)
        img=fftconvolve(np.pad(img.astype(np.float32),pad,mode='edge'),v.astype(np.float32).reshape((-1,1,1) if k==0 else (1,-1,1)),mode='valid',axes=k)
    return img
if __name__=='__main__':
    sig=64
    modes=['dense','minimax','dual','fixed','eight','four']
    print(weights(),flush=True)
    for name,img in sources({}):
        h,w,c=img.shape
        gt=ref(img)
        print(name,end=' ',flush=True)
        for m in modes:
            g=blur(img,grid(w,h,m),weights())
            xy=(np.mgrid[0:h:3,0:w:3]+.5)/32
            out=np.stack([nd.map_coordinates(g[:,:,i],xy,order=1) for i in range(c)],axis=-1)
            err=out-gt[::3,::3]
            print('%s %.2f/%.1f'%(m,np.mean(err**2)**.5,abs(err).max()),end=' ',flush=True)
        print()
