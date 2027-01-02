#!/usr/bin/env python3
"""Exact audit of six binary witnesses. Only binary.csv required.
Usage: python3 six.py tables/binary.csv
Uses positive polynomial coefficients on two half lines. No numerical sampling.
"""
import csv,hashlib,sys
from fractions import Fraction as F
from math import comb
from pathlib import Path
from itertools import product
if not __debug__:raise RuntimeError("Enable assertions")
raw=Path(sys.argv[1]).read_bytes()
print('binary.csv',hashlib.sha256(raw).hexdigest())
rows=[tuple(map(int,row)) for row in csv.reader(raw.decode().splitlines())]
assert len(rows)==6 and all(len(row)==103 for row in rows)
assert all(a[2]==b[1] for a,b in zip(rows,rows[1:]))
assert all(row[1]<row[2] for row in rows)
M=2**20
def mul(a,b):
    h=[0]*(len(a)+len(b)-1)
    for i,s in enumerate(a):
        for j,t in enumerate(b):
            h[i+j]+=s*t
    return h
def sumprod(vectors,weights):
    return [sum(x*y for x,y in zip(col,weights)) for col in zip(*vectors)]
def ev(p,n,d):
    return sum(c*n**k*d**(len(p)-1-k) for k,c in enumerate(p))
I=range(-9,10)
sq={i:i*i for i in I}
# Form the full product, intentionally retaining both odd denominators.
e={i:(sq[i]-min(sq[j] for j in I if (i-j)%4==0)) for i in I}
assert all(x%8==0 for x in e.values())
e={i:s//8 for i,s in e.items()}
d=[]
for r in range(4):
    powers=[e[i] for i in I if i%4==r]
    d.append([powers.count(k) for k in range(max(powers)+1)])
G=mul([4],mul(mul(*d[:2]),mul(*d[2:])))
P={}
for i in I:
    p=[0]*e[i]+[1]
    for r in range(4):
        if i%4!=r:p=mul(p,d[r])
    P[i]=p+[0]*(len(G)-len(p))
assert sumprod(list(P.values()),[1]*len(I))==G
assert all(P[i]==P[-i] for i in I)
U=sumprod(list(P.values()),list(sq.values()))
D=mul(G,G)
J=tuple(product(range(10),repeat=2))
PP=[mul(P[i],P[j]) for i,j in J]
cap=[(2 if i else 1)*(2 if j else 1) for i,j in J]
assert sumprod(PP,cap)==D
print("Degrees of v and response",len(G)-1,len(D)-1)
def locate(t):
    S=1<<112
    p=[128*u-t*g for u,g in zip(U,G)]
    l,h=0,S
    assert ev(p,l,S)<0<ev(p,h,S)
    while h-l>1:
        x=(l+h)//2
        if ev(p,x,S)<0:l=x
        else:h=x
    assert ev(p,l,S)<=0<=ev(p,h,S)
    return l,h,S
# Substitute y=(a+b*z)/(c+d*z) and clear denominator (c+d*z)^64.
# z ranges over [0,+infinity]. Ratios of coefficients bound the quotient.
def transform(poly,a,b,c,d):
    n=len(poly)-1
    h=[0]*(n+1)
    for k,f in enumerate(poly):
        if f:
            x=[comb(k,i)*a**(k-i)*b**i for i in range(k+1)]
            y=[comb(n-k,i)*c**(n-k-i)*d**i for i in range(n-k+1)]
            z=mul(x,y)
            for j,val in enumerate(z):h[j]+=f*val
    return h
def cap_interval(R,tr):
    A=transform(R,*tr)
    B=transform(D,*tr)
    assert min(B)>0
    top=max((F(a,b),k) for k,(a,b) in enumerate(zip(A,B)))
    return top
margin=255
for idx,(t,L,H,*pixels) in enumerate(rows):
    assert 2*128<=t<=1320
    assert all(0<=x<=c for x,c in zip(pixels,cap))
    R=sumprod(PP,[255*x for x in pixels])
    l,h,S=locate(t)
    assert (not idx or l*M>L*S) and (idx==5 or h*M<H*S)
    target=F(ev(R,l,S),ev(D,h,S))
    target_hi=F(ev(R,h,S),ev(D,l,S))
    print("row",idx+1,"v",F(t,128),"white pixels",sum(pixels),
          "y",float(F(l,S)),"target lower",float(target))
    tr=[]
    if idx:tr.append(("left",(0,L,M,M)))   # [0,L/M]
    if idx<5:tr.append(("right",(H,M,M,0))) # [H/M,+inf]
    for side,map_ in tr:
        bound,k=cap_interval(R,map_)
        assert k==(64 if side=="left" else 0)
        cut=L if side=="left" else H
        assert bound==F(ev(R,cut,M),ev(D,cut,M))
        diff=target-bound
        if idx==1 and side=="left":
            assert target_hi-bound<F("2.05277641")
        print(" ",side,"peak control",k,"upper",float(bound),"gap lower",float(diff))
        margin=min(margin,diff)
print("Global guaranteed margin",float(margin))
assert margin>F("2.05277640")
print("PASS including shared boundaries, y=0 and the limit at infinity")
