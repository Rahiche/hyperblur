"""One-sided reconstruction in exact-decimal arithmetic at the centre and a separate float64 grid sweep.
Run with Python >= 3.10 and NumPy. No production library needed. See review for scope."""
import csv,math
import numpy as np
from decimal import Decimal as D, getcontext
getcontext().prec=75
nodes=list(range(-3,5))
def lag(u):
 return [math.prod((u-m)/(j-m) for m in nodes if m!=j) for j in nodes]
with open('centre.csv','w') as f:
 out=csv.writer(f);out.writerow(['coefficient','h_over_sigma','abs_peak_error','decay_order'])
 u=D('.5')
 for a in map(D,['0','.20','.25','.3','.5']):
  prev=None
  for n in (4,8,16,32,64):
   def S(b):
    return sum(l*(b*((j-u)/n)**2).exp() for j,l in zip(nodes,lag(u)))
   error=abs(S(a-D('.5'))/S(a)-1)
   out.writerow([a,1/n,'%.10e'%float(error),'' if prev is None else round(math.log2(prev/error),6)])
   prev=error
# Compare untruncated one-dimensional kernel on the integer pixel lattice to
# its reconstruction from full-kernel samples taken every h pixels. Use the
# same common normalization in each shifted copy. Tail omitted outside 12 sigma.
# This is not the vertical projection path or the finite-support clamped code.
with open('stencil.csv','w') as f:
 out=csv.writer(f);out.writerow(['sigma','step','coefficient','max_centre_relative_error','max_scaled_half_l1','max_mass_drift'])
 for sigma in (16.,17.5,31.75,32.,48.,64.,96.):
  step=int(sigma/4)
  x=np.arange(-math.ceil(12*sigma),math.ceil(12*sigma)+1)
  g=np.exp(-.5*(x/sigma)**2)
  u=np.arange(step)/step
  delta=(np.array(nodes)-u[:,None])*step/sigma
  l=np.array([lag(t) for t in u])
  z=np.exp(-.5*(x[None,None,:]/sigma-delta[:,:,None])**2)
  for a0 in range(101):
   a=a0/200
   w=l*np.exp(a*delta**2)
   w/=w.sum(axis=1,keepdims=True)
   result=np.einsum('ij,ijk->ik',w,z)
   err=result-g
   out.writerow([sigma,step,a,abs(err[:,len(x)//2]).max(),127.5*abs(err).sum(axis=1).max()/g.sum(),abs(err.sum(axis=1)).max()/g.sum()])
