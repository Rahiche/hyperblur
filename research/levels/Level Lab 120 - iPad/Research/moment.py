from basic import *
v=np.linspace(2,165/16,49)[1:-1];t=kernel(v)
for a,b in [(3.125,5.125),(3.25,5.25),(3.25,5.5),(3.125,5.5),(3.125,5.25),(3.0,5.25),(3.25,5.375),(3.125,5.375)]:
 n=np.array([2,a,b,165/16])
 A=kernel(n)
 e=np.array([positive(A,y,n,z,0.00001)[0] for y,z in zip(t,v)])
 print(a,b,[round(float(max(e[g])),4) for g in [v<a,(v>=a)&(v<=b),v>b]],flush=True)
