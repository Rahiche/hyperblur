exec(open('build/weave/rank.py').read().split('for name in')[0])
h,w=320,1024
y,x=np.mgrid[-6:(h+31)//32+6,-6:(w+31)//32+6]
for n,args in top:
    u,v=pattern(args)
    a=x[:,:,None]*32+2*u[y%4,x%8]
    b=y[:,:,None]*32+2*v[y%4,x%8]
    values=[]
    for t0 in range(16):
        g=sum(np.stack([((a+i+t0)//3+(b+j)//5)%2,((3*(a+i+t0)+5*(b+j))%37<7),((a+i+t0)//5+(b+j)//3)%2, ((a+i+t0)//4+(b+j)//4)%2],-1).mean(axis=2)*255/4 for i in range(2) for j in range(2))
        from scipy.signal import fftconvolve
        res=fftconvolve(g,np.outer(t.weights(),t.weights())[:,:,None],mode='valid',axes=(0,1))
        values.append(res)
    print(n,np.mean(np.diff(values,axis=0)**2,axis=(0,1,2))**.5)
