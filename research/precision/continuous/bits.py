"""Finite-precision sensitivity for six unmodified levels."""
import json,csv
from itertools import pairwise
from rounding import rounded,upper
ks=json.load(open('certificates/rounding.json'))['knots']
assert __debug__ and len(ks)==6
with open('../results/bits.csv','w') as f:
 w=csv.writer(f);w.writerow(('bit_count','m','six_upper_leaves','gaps_proved','minimum_lower','minimum_upper'))
 for bits in range(8,18):
  m=2**bits-1
  n=0
  for a,b in pairwise(ks):
   try:rounded(a,b,m);n+=1
   except ArithmeticError:pass
  try:h=upper(ks,m)
  except ArithmeticError:h=0
  ans=[bits,m,h,n,max(6,n+2),6 if h else 7]
  assert ans[-1]>=ans[-2]
  w.writerow(ans);print(ans,flush=True)
