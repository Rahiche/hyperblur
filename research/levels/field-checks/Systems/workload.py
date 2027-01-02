"""Model demand of a tiled query-aware renderer for the demo's known focus band.
This estimates dispatches only. No GPU model or speed claims. Standard Python."""
import math,csv
from statistics import mean
from bisect import bisect_right
knots = [x/2**57 for x in [288230376151711744,402125246954139253,564579374469099472,779170070444464800,1073328347250166344,1486187877032263680]]
def variance(d):
    u=min(1.,max(0.,(d-.085)/.395))
    return 2+8.3125*u*u*(3-2*u)
def band(d):
    return min(4,bisect_right(knots,variance(d))-1)
def covering(w,h,t,tx=16,ty=8):
    # Cover all output queries whose spatial bilinear footprint might touch the
    # indicated grid tile. Expand tile by one full grid pixel on each side.
    # Extra expansion 1e-5 in normalized y guards numerical boundary cases.
    # Force both bases of a six-field interval even for zero-weight endpoints.
    tilt=.15*math.cos(1.85*t)
    base=.49+.135*math.sin(2.05*t)
    rows=(h+ty-1)//ty
    halo=math.ceil(9/ty)
    totals=[0]*8
    for x in range(0,w,tx):
        domains=[[],[],[],[]]
        a=base+tilt*((x-1)/w-.5)
        b=base+tilt*((min(x+tx,w)+1)/w-.5)
        for y in range(0,h,ty):
            lo=(y-1)/h-max(a,b)-1e-5
            hi=(min(y+ty,h)+1)/h-min(a,b)+1e-5
            l=max(0.,lo,-hi)
            r=max(abs(lo),abs(hi))
            # 6: adjacent reads everywhere, incl. sharp band. 4: dense.
            domains[0].append((1<<(band(r)+2))-(1<<band(l)))
            domains[1].append(15)
            # Optimized counterparts for both: skip sharp, bypass constant
            # regions where the needed kernel is an endpoint of the bank.
            domains[2].append(0 if r<.035 else 32 if l>.48 else 1 if r<.085 else domains[0][-1])
            domains[3].append(0 if r<.035 else 8 if l>.48 else 1 if r<.085 else 15)
        for i,col in enumerate(domains):
            for j,v in enumerate(col):
                f=0
                for u in range(max(j-halo,0),min(j+halo+1,rows)): f|=col[u]
                totals[2*i]+=bin(v).count('1')
                totals[2*i+1]+=bin(f).count('1')
    return [c/(rows*math.ceil(w/tx)) for c in totals]
with open('tile_demand.csv','w',newline='') as f:
    writer=csv.writer(f)
    writer.writerow(['grid','height','t']+[f'{name}_{axis}' for name in ['six','four','six_bypass','four_bypass'] for axis in ['vertical','horizontal']])
    for g in [480,1040,1360]:
        h=g*9//16
        measures=[]
        for i in range(48):
            m=covering(g,h,i*.141)
            writer.writerow([g,h,i*.141]+m)
            measures.append(m)
        print('Mean grid layers per pass: vertical/horizontal, six, four, six+bypass, four+bypass')
        print(g,' '.join(f'{mean(u):.4f}' for u in zip(*measures)))
