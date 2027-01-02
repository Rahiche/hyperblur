from test import *
from PIL import Image
from scipy.fft import next_fast_len,rfft,irfft
def reference(x,s):
 y=x[:,:,:3].astype(float)
 for axis in (0,1):
  z=np.moveaxis(y,axis,-1);shape=z.shape;z=z.reshape(-1,z.shape[-1])
  rows,L=z.shape
  r=5*s;n=next_fast_len(L+2*r)
  k=np.zeros(n);i=np.arange(-r,r+1);k[i]=np.exp(-.5*(i/s)**2);k/=k.sum()
  f=rfft(k)
  dest=np.empty_like(z)
  for j in range(0,rows,256):
   v=np.pad(z[j:j+256],((0,0),(r,r)),mode='edge')
   dest[j:j+256]=irfft(rfft(v,n=n)*f,n=n)[:,r:r+L]
  y=np.moveaxis(dest.reshape(shape),-1,axis)
 return y
def run(w,h,s,modes):
 x=np.asarray(Image.open('../../../docs/assets/tokyo_neon.jpg').resize((w,h)).convert('RGBA'))
 y=x.copy();q=a.build(w,h,s);assert q
 r=reference(x,s);t=np.empty(6)
 for mode in modes:
  a.run(q,x.ctypes.data,x.strides[0],y.ctypes.data,y.strides[0],mode,t.ctypes.data)
  e=abs(y[:,:,:3]-r)
  print(s,mode,'max=%.7f'%np.max(e),np.sum(e>.5),round(np.sum(t),3),flush=True)
 a.release(q)
if __name__=='__main__':
 for s in (16,32,48,64,96):run(1344,864,s,list(map(int,sys.argv[1:])))
