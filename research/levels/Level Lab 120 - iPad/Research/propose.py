"""Generate rational candidates. All decisions are checked by verify.py using integers."""
from basic import positive, kernel
from rank import dual
import numpy as np, csv,itertools
from pathlib import Path
base=Path(__file__).resolve().parent
knots=np.array([2,3.25,5.5,165/16])
A=kernel(knots)
B=2**22;N=128
rows=[]
for j in range(N+1):
 z=2+133*j/(16*N)
 if j in (0,N):w=[B,0,0,0] if not j else [0,0,0,B]
 else:
  err,u=positive(A,kernel(np.array([z]))[0],knots,z,margin=0.00002)
  assert err<2 and u is not None
  # Impose exact mass and exact moment at LUT nodes. Solve 20x + 56y + 133z = 133t.
  a,b,c,d=u*B
  def candidates():
   for r in range(round(d/4)-3,round(d/4)+4):
    f=133*(j*(B//N)-4*r)//4
    # 5x + 14y = f
    for y in range(round(c)-10,round(c)+11):
     if (f-14*y)%5:continue
     x=(f-14*y)//5
     yield [B-x-y-4*r,x,y,4*r]
  w=min(candidates(),key=lambda q:np.linalg.norm(np.array(q)-u*B))
 rows.append(w)
with open(base/'bank.csv','w') as h:
 csv.writer(h).writerows(rows)
lower=kernel(np.array([2.,3.,7.,165/16]))
with open(base/'faces.csv','w') as h:
 for s in itertools.product([-1,1],repeat=3):
  val,coeff=dual(lower,(1,)+s)
  csv.writer(h).writerow(np.rint(32767*coeff).astype(int))
print('Wrote bank and face witnesses')
