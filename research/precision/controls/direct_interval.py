#!/usr/bin/env python3
"""Independent integer checks for the HyperBlur interpolation tables.

Run with assertions, Python >= 3.10, standard library only.
    python3 -B direct_interval.py "/path/to/research/precision"

Reads proposed positions, signed tap tables, events, lines and dual multipliers.
Ignores reported leaf counts, saved bounds, all proof code and all result CSVs.
Uses coordinate intervals instead of the likelihood-ratio / TV drift enclosure.
An AssertionError or a depth failure is inconclusive, never a disproof.

Logical inputs are the event characterization of d, the positive derivative
of variance, the two gaps arguments and the product expansion of section 6.
This is supplemental numerical proof work, not formal proof verification.
"""
import argparse
from fractions import Fraction
from itertools import pairwise, product
import json
from pathlib import Path

if not __debug__:
    raise RuntimeError("Please run Python with assertions enabled.")

Q = 2**68                         # probability and variance scale
U = 2*Q*Q                         # d and event scale
A, B = 2*Q, 165*Q//16             # target variance interval
Q0 = 2**57                        # only for decoding historical files
R = Q//Q0
S = 10**8                         # dual matrix and multiplier scale


def floor_example():
    """Exact rational counterexample for the first interpolation bound."""
    x = Fraction(13, 16)
    t = [i*i for i in range(-9, 10)]
    w = [x**j for j in t]
    p = [s/(4*sum(w[i % 4::4])) for i, s in enumerate(w)]
    v = sum(j*s for j, s in zip(t, p))
    loss = Q0 - sum(int(s*Q0) for s in p)
    err = Fraction(255, 2)*(1 - (1-Fraction(loss, Q0))**2)
    old = Fraction(255*20, 2*Q0)
    assert 2 < v < Fraction(165, 16) and loss == 13 and err > old
    print("§4.1 counterexample at r=9,c=4,x=13/16. Mass loss", loss, "/ 2^57")


def divide(x, y, shift):
    """Floor Q (x/y) 2^shift, including for negative x."""
    if shift >= 0:
        return ((Q*x) << shift)//y
    return (Q*x)//(y << (-shift))


class Family:
    def __init__(self, radius, classes):
        self.r = radius
        self.c = classes
        self.indices = range(radius+1)
        self.T = [i*i for i in self.indices]
        self.w = [1] + [2]*radius
        # After folding +/- coordinates the three c=4 classes are 0, 2
        # and odd, with masses 1/4, 1/4 and 1/2 respectively.
        self.g = [min(i % classes, -i % classes) for i in self.indices]
        self.den = [4, 2, 4] if classes == 4 else [1]
        # Divide out x^min(T) separately in each class.
        self.power = [j - g*g for j, g in zip(self.T, self.g)]
        self.degree = max(self.power)
        # A folded triangle stores 255 times K, times exchange multiplicity.
        # Dividing its absolute sum by U evaluates d. For an event multiply by 2.
        self.tri = [(i, j, 255 if i == j else 510)
                    for i in self.indices for j in range(i+1)]

    def raw(self, i, d):
        """Integer monomials at x=i/2^d, scaled by 2^(degree*d)."""
        a = [(w*pow(i,t)) << (d*(self.degree-t))
             for w,t in zip(self.w, self.power)]
        z = [0]*len(self.den)
        for g,s in zip(self.g,a):
            z[g] += s
        z = [s*h for s,h in zip(z, self.den)]
        v = sum(t*(x*Q//z[g]) for t,x,g in zip(self.T,a,self.g))
        return a,z,v,d

    def marginal_box(self, left, right):
        # Nonnegative coefficients make every numerator and denominator
        # nondecreasing. Divide the smaller numerator by the larger denominator
        # and conversely, putting both on one scale before integer division.
        delta = (right[3]-left[3])*self.degree
        p = [divide(x, right[1][g], delta) for x,g in zip(left[0],self.g)]
        q = [-divide(-x, left[1][g], -delta) for x,g in zip(right[0],self.g)]
        assert all(0 <= l <= u for l,u in zip(p,q)) and sum(p) <= Q <= sum(q)
        return p,q

    def square(self, p):
        return [z*p[i]*p[j] for i,j,z in self.tri]

    def bounds(self, left, right):
        p,q = self.marginal_box(left,right)
        return self.square(p),self.square(q)

    def exact(self, v):
        """Enclose the exact kernel at the given variance."""
        d = 47
        x,y = 1 << (d-1), 1 << d
        while y-x > 1:
            mid = (x+y)//2
            if self.raw(mid,d)[2] < v:
                x = mid
            else:
                y = mid
        a,b = self.raw(x-1,d),self.raw(y+1,d)
        assert a[2]+sum(self.T) < v <= b[2]
        return self.bounds(a,b)

    def cover(self, test):
        """Adaptive dyadic bisection. Only accepted leaves count."""
        def scan(i, d, left, right):
            # Folded probabilities were floored individually at each endpoint.
            # Monotonicity of the true variance gives this enclosure for the cell.
            u,v = max(A,left[2]),min(B,right[2]+sum(self.T))
            if u > v:
                return 0
            if test(u,v,left,right):
                return 1
            assert d < 38, ("unresolved variance cell", u, v)
            z = self.raw(2*i+1,d+1)
            return (scan(2*i,d+1,left,z) + scan(2*i+1,d+1,z,right))

        a,b = self.raw(1,1),self.raw(2,1)
        assert a[2]+sum(self.T) < A < B < b[2]
        count = scan(1,1,a,b)
        assert count > 0
        return count

    def levels(self, levels, fit):
        """Fit tables are actual taps. Log tables only choose exact-kernel variances."""
        result = []
        for q in levels:
            assert len(q) == self.r+1 and min(q) >= 0
            for g in range(self.c):
                mass = sum(q[abs(j)] for j in range(-self.r,self.r+1) if j % self.c == g)
                assert mass*self.c == 2**24
            p = [x*y*(Q//2**24) for x,y in zip(q,self.w)]
            v = sum(x*y for x,y in zip(p,self.T))
            assert sum(p) == Q
            if fit:
                k = self.square(p)
                result.append((v,k,k))
            else:
                result.append((v,*self.exact(v)))
        return result

    def upper(self, levels, eps, m):
        """m=0 is real. Otherwise cover all m' >= m as well as real."""
        assert levels[0][0] == A and levels[-1][0] == B
        assert all(a[0] < b[0] for a,b in pairwise(levels))
        def visit(u,v,left,right):
            low,high = self.bounds(left,right)
            for (a,X,Y),(b,Z,W) in pairwise(levels):
                if u > b or v < a:
                    continue
                scale = 2*m if m else 1
                n = (b-a)*scale
                offset = b-a if m else 0
                # Real t plus the full permissible rounding displacement.
                # The maximum norm over boxes is convex in t. Check endpoints.
                for t in (max(0,(u-a)*scale-offset),min(n,(v-a)*scale+offset)):
                    val = 0
                    limit = eps*U*n
                    for x,y,z,w,l,r in zip(X,Y,Z,W,low,high):
                        val += max(n*(r-x)+t*(x-z),n*(y-l)+t*(w-y))
                        if val > limit:
                            return False
            return True
        return self.cover(visit)

    def dual(self, matrices, mask, u, v, left, right):
        """Check the filter without the stored distance L or any stored residual bounds."""
        assert self.r == 9 and self.c == 4
        p,q = self.marginal_box(left,right)
        # Any J,z suffice if their recomputed residual passes. Try nearby ones first.
        closest = lambda item: abs((item["l"]+item["r"])*R - (u+v))
        for item in sorted(matrices,key=closest):
            J,z = item["J"],item["z"]
            assert len(z) == 4 and len(J) == 10 and all(len(row) == 10 for row in J)
            assert all(J[i][j] == J[j][i] for i,j,_ in self.tri)
            rho = max(abs(x) for row in J for x in row)
            eta = bmax = 0
            for i,row in enumerate(J):
                # Bound ((T-J)p - Cz)_i for all true p in the box.
                g = {0:0, 2:1, 1:2}[self.g[i]]
                l = h = -Q*(z[g]+i*i*z[3])
                for j,x in enumerate(row):
                    t = (S if 10*i+j in mask else -S)-x
                    bmax = max(bmax,abs(t))
                    l += min(t*p[j],t*q[j])
                    h += max(t*p[j],t*q[j])
                eta = max(eta,abs(l),abs(h))
            # rho + 2 eta + (2/255) max |T-J| <= .99, with scales cleared.
            if 100*(255*(Q*rho+2*eta)+2*Q*bmax) <= 99*S*Q*255:
                return True
        return False

    def lower(self, data, eps, m=0, matrices=None):
        """eps includes nodal allowance for ordinary fitted lower tests.
        For m=0 the ordinary gap applies to real and to all m' >=255.
        Positive m requests the signed rounding bonus at this specific m.
        Matrices request the 0.99-code product allowance for real interpolation.
        """
        a,b,p,L,H,mask = data
        mask = set(mask)
        k = self.r+1
        assert 0 <= min(mask) and max(mask) < k*k
        assert all((i*k+j in mask)==(j*k+i in mask) for i,j,z in self.tri)
        idx = [n for n,(i,j,z) in enumerate(self.tri) if k*i+j in mask]
        a,b,p = a*R,b*R,p*R
        L,H = L*R**3,H*R**3
        assert (H-L) % (b-a) == 0
        def line(v):
            return L+(v-a)*((H-L)//(b-a))

        if matrices is not None:
            assert m == 0 and eps == 1 and matrices
            rad = gain = 0
        elif m:
            rad = (B-A)//(2*m)+1
            assert 2*rad*m > B-A
            gain = abs(L-H)//(2*m+1)
        else:
            rad = (B-A)//1020+1
            assert 2*rad*510 > B-A
            gain = 0
        assert A <= a < p-rad <= p+rad < b <= B
        uses = 0

        def visit(u,v,left,right):
            nonlocal uses
            outside = u <= a or v >= b
            inside = u <= p+rad and v >= p-rad
            if not (outside or inside):
                return True
            low,high = self.bounds(left,right)
            if outside:
                margin = 2*sum(low[t] for t in idx)*(b-a) - max(line(u),line(v))
                if margin < 0:
                    return False
                if matrices is not None and 100*margin < U*(b-a):
                    if not self.dual(matrices,mask,u,v,left,right):
                        return False
                    uses += 1
            if inside:
                required = 100*eps + (99 if matrices is not None else 0)
                top = 200*sum(high[t] for t in idx) + required*U
                if top*(b-a) >= 100*(min(line(u),line(v))+gain):
                    return False
            return True

        count = self.cover(visit)
        return count if matrices is None else (count,uses)

    def four(self, cuts):
        """Construct four fresh midpoint witnesses, with no line or mask reuse."""
        assert len(cuts) == 5 and all(a<b for a,b in pairwise(cuts))
        leaves = []
        for low,high in pairwise(cuts):
            a,b = low*R,high*R
            X = self.exact(a)[0]
            Y = self.exact(b)[0]
            Z = self.exact((a+b)//2)[0]
            idx = [k for k in range(len(X)) if X[k]+Y[k] > 2*Z[k]]
            mask = set()
            for k in idx:
                i,j,_ = self.tri[k]
                mask.update([i*10+j,j*10+i])
            def ep(T):
                return (2*sum(T[k] for k in idx)//R**2 - 2*Q0**2//320)*(high-low)
            leaves.append(self.lower([low,high,(low+high)//2,ep(X),ep(Y),mask],2))
        return leaves


def run(evidence):
    folder = evidence / "continuous" / "certificates"

    def read(name):
        def forbid(value):
            raise ValueError("Expected integer certificate values")
        with (folder/(name+".json")).open() as stream:
            return json.load(stream, parse_float=forbid, parse_constant=forbid)

    floor_example()
    special = Family(9,4)
    rounded = read("rounding")
    threshold = read("threshold")
    dual = read("tangent-dual")
    print("Real and all m>=255, four gaps",special.four(rounded["lowergrid"]),flush=True)

    def unpack(row):
        # Ignore the reported leaf count, radius and gain.
        _,a,b,p,_,l,h,_,mask = row
        return a,b,p,l,h,mask

    bonus = [unpack(x) for x in rounded["bonus"]]
    assert len(bonus) == len(dual) == 5
    assert all(a[1] <= b[0] for a,b in pairwise(bonus))
    print("Real fit, tolerance 1, (leaves, dual checks) per gap",
          [special.lower(z,1,matrices=d) for z,d in zip(bonus,dual)],flush=True)
    for bits in range(8,13):
        m = 2**bits-1
        gaps = bonus if bits < 11 else [unpack(x) for x in threshold[str(m)]["masks"]]
        assert len(gaps) == 5 and all(a[1] <= b[0] for a,b in pairwise(gaps))
        print("Five gaps at m",m,[special.lower(z,2,m=m) for z in gaps],flush=True)
    for m,rows in [(0,rounded),(8191,threshold["8191"])]:
        levels = [(u*R,*special.exact(u*R)) for u in rows["knots"]]
        assert len(levels) == 6
        print("Six exact levels at m (0 denotes real)",m,special.upper(levels,2,m),flush=True)

    alt = read("relocated")
    for r,c in product([9,11,13,15],[4,1]):
        family = Family(r,c)
        data = read(f"r{r}-c{c}")
        uppers,lowers = [],[]
        # eps, number of levels, fitted. The m=255 envelope covers real and
        # all finer weights. The special real six-level bank was checked above.
        for eps,n,fit in [(1,9,False),(2,7,False),(4,5,False),
                          (1,7,True),(2,5,True),(4,4,True)]:
            levels = family.levels(data[("fit" if fit else "log")+str(n)],fit)
            assert len(levels) == n
            uppers.append(family.upper(levels,eps,255))
        # Effective tolerance = eps for exact, 2*eps for fitted. n-2
        # disjoint gaps force n levels because both endpoints are mandatory.
        for eps,n in [(1,9),(2,7),(4,5),(8,4)]:
            if (r,c,eps)==(9,4,2):
                lowers.append("special")
                continue
            gaps = data["witness"+str(eps)]
            if len(gaps)<n-2:
                gaps = alt[f"{r}-{c}-{eps}"]["masks"]
            assert len(gaps) == n-2 and all(a[1]<=b[0] for a,b in pairwise(gaps))
            lowers.append(sum(family.lower(z,eps) for z in gaps))
        print("Family",r,c,"upper leaves",uppers,"lower leaves",lowers,flush=True)
    print("Passed the finite bounds for Tables 1 and 2. No asymptotic or GPU claims tested.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence",type=Path,help="Path to the Evidence directory")
    run(parser.parse_args().evidence)
