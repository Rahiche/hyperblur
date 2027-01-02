from cases import *
from summary import write,median
import random
dest=Path('ablation');dest.mkdir(exist_ok=True)
impl=C.CDLL('./ablation.dylib')
init=bind(impl,'create',V,I,I)
release=bind(impl,'destroy',None,V)
choose=bind(impl,'chooseTaps',None,V,I,V)
probe=bind(impl,'probe',None,V,V,V,I,V)
methods=['fit16','plain16','cubic']
banks=['balanced','gaussian']
def compare(a,b):
    # All RGB pixels, excluding alpha. Normalize RMS and MAE over all channels.
    mae=ss=mx=nonzero=0
    for y in range(0,H,128):
        d=np.abs(a[y:y+128,:,:3].astype(np.float32)-b[y:y+128,:,:3])
        mae+=float(d.sum(dtype=np.float64))
        ss+=float((d*d).sum(dtype=np.float64))
        mx=max(mx,float(d.max()))
        nonzero+=np.count_nonzero(d)
    n=W*H*3
    return math.sqrt(ss/n),mae/n,mx,nonzero/n
def psnr(r):return 20*math.log10(255/r)
def main():
    blobs=inputs()
    sources=[cv.imdecode(b,dec[8]) for b in blobs]
    ctx=[init(W,H),init(W,H)]
    kernels={}
    for i,p in enumerate(ctx):
        f=np.empty(7,np.float32);choose(p,i,f.ctypes.data)
        ww=np.r_[f[:0:-1],f].astype(float)
        v=float(np.dot(np.arange(-6,7)**2,ww))
        assert abs(ww.sum()-1)<1e-6 and abs(v-(4-5/12+1/(12*32*32)))<2e-6
        kernels[banks[i]]=dict(half=f.tolist(),moment=v,phaseMasses=[float(ww[np.arange(-6,7)%4==j].sum()) for j in range(4)])
    (dest/'kernels.json').write_text(json.dumps(kernels,indent=1))
    buf=np.empty((270,480,4),np.uint8)
    out=np.empty((H,W,4),np.uint8)
    times=np.zeros(3,np.float64)
    handle=out.ctypes.data;ptr=buf.ctypes.data;tp=times.ctypes.data
    order=[(i,j) for i in range(2) for j in range(3)]
    checks={}
    samples=[]
    for block in range(1,5):
        rng=random.Random(1723+block)
        ids=[0,1]*8;rng.shuffle(ids)
        for ix,i in enumerate([0,1,0,1]+ids,-4):
            rng.shuffle(order)
            for k,j in order:
                src=sources[i];p=ctx[k]
                t=time.perf_counter_ns()
                cv.cvtColor(src,cv.COLOR_BGR2BGRA,dst=buf)
                a=time.perf_counter_ns()
                probe(p,ptr,handle,j,tp)
                b=time.perf_counter_ns()
                data=encode(out)
                c=time.perf_counter_ns()
                h=digest(data)
                assert checks.setdefault((i,k,j),h)==h
                if ix>=0:
                    samples.append(dict(block=block,iteration=ix,photo=photos[i],kernel=banks[k],draw=methods[j],
                                   input_pack_ms=(a-t)/1e6,reduce_ms=times[0],filter_ms=times[1],draw_ms=times[2],
                                   packed_to_output_ms=(b-a)/1e6,from_decoded_ms=(b-t)/1e6,
                                   encode_ms=(c-b)/1e6,from_decoded_incl_JPEG_ms=(c-t)/1e6))
                del data
    write(dest/'trials.csv',samples)
    quality=[]
    for i,src in enumerate(sources):
        cv.cvtColor(src,cv.COLOR_BGR2BGRA,dst=buf)
        base=cv.imdecode(blobs[i],cv.IMREAD_COLOR)
        g=cv.getGaussianKernel(513,64,cv.CV_32F)
        target=cv.sepFilter2D(base.astype(np.float32),cv.CV_32F,g,g,borderType=cv.BORDER_REPLICATE)
        results={}
        for k,j in order:
            probe(ctx[k],ptr,handle,j,tp)
            results[k,j]=out.copy()
        suite=Suite()
        assert np.array_equal(results[0,0],suite.filter(src,8,'bgra'))
        suite.close()
        for k,j in sorted(order):
            z=results[k,j]
            output=encode(z);assert digest(output)==checks[i,k,j]
            post=cv.imdecode(output,cv.IMREAD_COLOR)
            assert post.shape==(H,W,3)
            rms,mae,mx,frac=compare(z,results[k,2])
            alt=compare(z,results[1-k,j])
            quality.append(dict(photo=photos[i],kernel=banks[k],draw=methods[j],rms_vs_own_cubic=rms,
                        mae_vs_own_cubic=mae,max_vs_own_cubic=mx,fraction_changed=frac,
                        rms_between_kernels=alt[0],max_between_kernels=alt[2],
                        before_dB=psnr(compare(z,target)[0]),post_dB=psnr(compare(post,target)[0])))
        del results,target
    write(dest/'quality.csv',quality)
    report=[]
    for k,j in sorted(order):
        def matches(r):return r['kernel']==banks[k] and r['draw']==methods[j]
        records=list(filter(matches,samples));qs=list(filter(matches,quality))
        r=dict(kernel=banks[k],draw=methods[j],n=len(records))
        r.update({key:median(records,key) for key in records[0] if key.endswith('_ms')})
        r.update({key:(max(a[key] for a in qs) if key.startswith('max') else st.mean(a[key] for a in qs)) for key in list(qs[0])[3:]})
        r.update({f'block{b}_draw_ms':median([x for x in records if x['block']==b],'draw_ms') for b in range(1,5)})
        report.append(r)
    write(dest/'summary.csv',report)
    print((dest/'summary.csv').read_text())
    for p in ctx:release(p)
if __name__=='__main__':main()
