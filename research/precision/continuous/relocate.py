"""Second attempt only if fixed witness locations leave open lower bounds.
The numerical root search suggests locations. Integer checks make every decision."""
import numpy as np
from scipy.optimize import root
from laws import kernels,norm
from variants import tables
from pathlib import Path
import check_counts as m, json, csv, itertools
def equalize(n,c,r):
 def margin(s):
  q=(np.r_[48,s,104]/32)**2-.25
  K=kernels(q,c,r)[0];t=np.linspace(.36,.62,35)[:,None]
  X=(1-t)*q[:-1]+t*q[1:]
  A=kernels(X.ravel(),c,r)[0].reshape((*t.shape[:1],len(q)-1,*K.shape[1:]))
  return norm(A-K[:-1]-(K[1:]-K[:-1])*t[:,:,None,None]).max(axis=0)
 res=root(lambda x:np.diff(margin(x)),np.geomspace(48,104,n)[1:-1],tol=1e-9)
 assert res.success
 return np.rint(np.r_[48,res.x,104]*10000).astype(int).tolist()
if __name__=='__main__':
 records=list(csv.DictReader(open('../results/supports.csv')));new={}
 for row in records:
  if row['minimum_lower']==row['attempted']:continue
  r=(int(row['support'])-1)//2;c=int(row['classes']);tol=int(row['budget'])*(2 if row['type']=='fit' else 1);n=int(row['attempted'])
  key=f'{r}-{c}-{tol}'
  if key in new:continue
  m.c=c;m.radius=r;m.V=4096;m.E=510*(2*r+1)*m.Q;m.xx=range(-r,r+1);m.ref.cache_clear()
  raw=equalize(n-1,c,r);cuts=[v*v*m.Q//(1024*10**8)-m.Q//4 for v in raw]
  assert cuts[0]==m.start and cuts[-1]==m.end and all(a<b for a,b in itertools.pairwise(cuts))
  trials=[];masks=[]
  for a,b in itertools.pairwise(cuts):
   try:
    trials.append(m.lower(a,b,tol));_,v,f,line,mask=m.witness(a,b)
    masks.append([a,b,v,line(a),line(b),mask])
   except ArithmeticError:trials.append(0)
  print(key,raw,trials,flush=True)
  new[key]=dict(widths=raw,leaves=trials,masks=masks)
 Path('certificates/relocated.json').write_text(json.dumps(new))
