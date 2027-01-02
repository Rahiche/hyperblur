"""Profile the small-error constants plus non-certified engineering alternatives.
See reproduce.sh for the separate integer certificate routines.
"""
import math, numpy as np,csv
from scipy.linalg import null_space
from scipy.optimize import linprog
from scipy.integrate import trapezoid,cumulative_trapezoid
from banks import bank,DEN
def family(v,c,r):
 v=np.atleast_1d(v);x=np.arange(-r,r+1);T=x*x
 # Group-wise normalizer and conditional moments for log x.
 group=(x[:,None]%c==x[None,:]%c)
 lo=-np.ones(len(v));hi=lo+1.
 for _ in range(57):
  lam=(lo+hi)/2
  raw=np.exp(lam[:,None]*T)
  p=raw/(c*(raw@group))
  less=p@T<v;lo[less]=lam[less];hi[~less]=lam[~less]
 U=T-c*((p*T)@group)
 a=p*U;b=p*(U*U-c*((p*U*U)@group))
 pv=a/(a@T)[:,None]
 pp=(b-pv*(b@T)[:,None])/(a@T)[:,None]**2
 assert abs(p@T-v).max()<1e-10
 return p,pv,pp
def outer(a,b):return a[:,:,None]*b[:,None,:]
def kernels(v,c,r):
 p,a,b=family(v,c,r)
 return outer(p,p),outer(a,p)+outer(p,a),outer(b,p)+2*outer(a,a)+outer(p,b)
def norm(K):return 127.5*np.sum(abs(K),axis=(-2,-1))
def tangent(p,c,r):
 x=np.arange(-r,r+1)
 basis=np.eye(r+1)[abs(x)]
 cons=np.vstack([(x%c==i)@basis for i in range(c)]+[(x*x)@basis])
 B=basis@null_space(cons)
 return np.stack([(np.outer(z,p)+np.outer(p,z)) for z in B.T],axis=-1)
def coefficient(H,p,c,r):
 # nondimensionalized LP. Collapse sign and exchange symmetries, keeping weights.
 M=tangent(p,c,r);i,j=np.triu_indices(r+1)
 d=H[i+r,j+r]*(1+(i>0))*(1+(j>0))*(1+(j!=i))*127.5/8
 A=M[i+r,j+r]*(1+(i>0))[:,None]*(1+(j>0))[:,None]*(1+(j!=i))[:,None]*127.5
 scale=abs(d).sum();d/=scale
 k,l=A.shape
 a=np.zeros(2*k+1);a[-1]=-1
 R=np.eye(k)
 rows=[];rhs=[]
 for stage in [0,1]:
  for sign in [-1,1]:
   v=np.zeros((k,2*k+1));v[:,k*stage:k*(stage+1)]=-R
   rows.append(np.c_[A*sign,v]);rhs.append(-stage*sign*d)
  z=np.zeros(2*k+1+l);z[l+k*stage:l+(stage+1)*k]=1;z[-1]=-1
  rows.append(z[None,:]);rhs.append(np.zeros(1))
 res=linprog(np.r_[np.zeros(l+2*k),1],A_ub=np.vstack(rows),b_ub=np.hstack(rhs),bounds=[(None,None)]*l+[(0,None)]*(2*k+1),method='highs')
 assert res.success and .499999<res.fun<1.000001,res.message
 return scale*res.fun
def laws(c,r,N):
 v=np.linspace(2,165/16,N)
 K,D,H=kernels(v,c,r);p=family(v,c,r)[0];s=norm(D);f=norm(H)/8
 g=np.array([coefficient(h,x,c,r) for h,x in zip(H,p)])
 a=trapezoid(np.sqrt(f),v);b=trapezoid(np.sqrt(g),v)
 return [2*r+1,c,N,a,b,a/np.sqrt(2),b/a,trapezoid(s,v)/2,min(g/f),max(g/f)]
def compare(c,n):
 # For a fair search over all monotone adjacent weights, use bisection on
 # the convex L1 objective for each query. This relaxes variance preservation.
 r=11;sig=np.linspace(48,104,2001);v=(sig/32)**2-.25
 target=kernels(v,c,r)[0]
 for mode in ['uniform','log','curvature','fit','free_weight','Hermite']:
  ss=np.linspace(48,104,n) if mode=='uniform' else np.geomspace(48,104,n)
  q=(ss/32)**2-.25
  if mode=='curvature':
   w=cumulative_trapezoid(np.sqrt(norm(kernels(v,c,r)[2])),v,initial=0)
   q=np.interp(np.linspace(0,w[-1],n),w,v)
  if mode=='fit':
   p=np.asarray(bank(n,'fit',c))[:,abs(np.arange(-11,12))]/DEN
   q=p@(np.arange(-11,12)**2);K=outer(p,p)
  else:K,D,_=kernels(q,c,r)
  i=np.clip(np.searchsorted(q,v)-1,0,n-2)
  h=(q[i+1]-q[i])[:,None,None];alpha=(v-q[i])[:,None,None]/h
  A,B=K[i],K[i+1];diff=B-A
  if mode=='free_weight':
   lo=np.zeros_like(h);hi=1+lo
   for _ in range(23):
    t=(lo+hi)/2
    ok=np.sum(np.sign(A+t*diff-target)*diff,axis=(1,2))<0
    lo[ok]=t[ok];hi[~ok]=t[~ok]
   alpha=t
  for quant in (False,True):
   t=np.rint(alpha*255)/255 if quant else alpha
   k=A+t*diff
   if mode=='Hermite':k=A+(3*t**2-2*t**3)*diff+h*t*(1-t)*((1-t)*D[i]-t*D[i+1])
   e=norm(k-target)
   yield [c,n,mode,int(quant),e.max(),np.sqrt(np.mean(e*e)),np.min(k)]
if __name__=='__main__':
 with open('../results/laws.csv','w') as f:
  wr=csv.writer(f);wr.writerow('width,classes,points,exact,product,free,ratio,speed_integral_over_two,min_fraction,max_fraction'.split(','))
  for c in (1,4):
   for r in (9,11,13,15):
    for N in (65,257):
     row=laws(c,r,N);wr.writerow(row);print(row,flush=True);f.flush()
 with open('../results/alternatives.csv','w') as f:
  wr=csv.writer(f);wr.writerow('classes,levels,mode,quantized,max_sampled,rms_sampled,min_entry'.split(','))
  for c in (1,4):
   for n in (4,5,7):wr.writerows(compare(c,n))
