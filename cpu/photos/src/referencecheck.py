"""Cross-check our scalar double reference with independent full-frame separable filtering."""
from shared import *
checks=[]
for i in [0,17]:
 a=cv.imread(f'data/{i}.jpg').astype(np.float64)
 xs,ys=xy(i)
 for s in sigmas:
  g=cv.getGaussianKernel(10*s+1,s,cv.CV_64F)
  alt=cv.sepFilter2D(a,-1,g,g,borderType=cv.BORDER_REPLICATE)
  delta=np.abs(alt[np.ix_(ys,xs)]-np.load(f'data/{i}-{s}.npy'))
  checks.append(dict(index=i,sigma=s,max_error=delta.max(),rms=np.sqrt((delta**2).mean())))
write('referencecheck.csv',checks)
err=max(r['max_error'] for r in checks)
status('Reference check',err)
assert err<1e-8
