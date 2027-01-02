"""Verify exact rational rebasing using Cramer’s rule."""
import csv
from pathlib import Path
from fractions import Fraction as F
assert __debug__
with Path(__file__).with_name("mix.csv").open() as f:
    W=[list(map(int,row)) for row in csv.reader(f)]
def det(X):
    if len(X)==1: return X[0][0]
    return sum((-1)**j*x*det([r[:j]+r[j+1:] for r in X[1:]]) for j,x in enumerate(X[0]))
def norm(I):
    A=[W[i] for i in I]
    d=det(A)
    assert d
    def coeff(w):
        a=[F(det(A[:j]+[w]+A[j+1:]),d) for j in range(4)]
        assert sum(a)==1
        assert [sum(t*row[i] for t,row in zip(a,A)) for i in range(4)]==w
        return sum(map(abs,a))
    return max(map(coeff,W))
for I in [[0,14,69,128],[0,12,58,128],[0,15,63,128]]:
    L=norm(I)
    print(I,float(L),L)
    if I==[0,14,69,128]: assert L<F(1661,1000)
    assert L<3
