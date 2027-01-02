from cases import *
import csv
def psnr(a):
    return 10*math.log10(255**2/float(np.mean(np.square(a,dtype=np.float64))))
def check_quality(suite):
    ids=json.loads(Path('digests.json').read_text())
    points=np.ix_(sample(H),sample(W))
    with open('quality.csv','w') as f:
        out=csv.writer(f)
        out.writerow(['photo','method','full_post_dB','sample_post_dB','sample_before_encoding_dB','peak_abs','output_bytes'])
        for i,(photo,data) in enumerate(zip(photos,inputs())):
            samples=np.empty((len(sample(H)),len(sample(W)),4),np.float32)
            base=cv.imdecode(data,cv.IMREAD_COLOR)
            base4=cv.cvtColor(base,cv.COLOR_BGR2BGRA)
            ref(W,H,base4.ctypes.data,samples.ctypes.data)
            target=samples[:,:,:3]
            # Independent whole-frame FP32 reference using same 513-tap Gaussian as sampling.
            g=cv.getGaussianKernel(513,64,cv.CV_32F)
            full=cv.sepFilter2D(base.astype(np.float32),cv.CV_32F,g,g,borderType=cv.BORDER_REPLICATE)
            delta=float(abs(target-full[points]).max())
            print('maximum sampled vs full reference difference',photo,delta)
            assert delta<0.01
            for key,(d,mode) in suite.cases.items():
                src=cv.imdecode(data,dec[d])
                output=suite.filter(src,d,mode)
                before=psnr(output[points][:,:,:3]-target)
                enc=encode(output)
                assert digest(enc)==ids[key][i]
                z=cv.imdecode(enc,cv.IMREAD_COLOR)
                assert z.shape==(H,W,3)
                sample_psnr=psnr(z[points]-target)
                # Accumulate in double precision without holding a large temporary.
                ss=0.;mx=0.
                for y in range(0,H,128):
                    e=z[y:y+128]-full[y:y+128]
                    mx=max(mx,float(abs(e).max()))
                    ss+=np.square(e,dtype=np.float64).sum()
                all_psnr=10*math.log10(255**2*H*W*3/ss)
                print(photo,key,round(all_psnr,3),round(sample_psnr,3),round(before,3),len(enc))
                out.writerow([photo,key,all_psnr,sample_psnr,before,mx,len(enc)])
            del full
def width(s):
    def crossing(q):
        idx=int(np.flatnonzero(s>=q)[0]);a,b=float(s[idx-1]),float(s[idx])
        return idx-1+(q-a)/(b-a)
    return crossing(229.5)-crossing(25.5)
def edges(suite):
    # 8 positions per 32-pixel tile phase in BOTH axes. Measure after Q95 encode,
    # selected decode, filtering, Q90 encode and full-size decoding.
    with open('edges.csv','w') as f:
        out=csv.writer(f);out.writerow(['axis','phase','method','before_px','post_px'])
        for axis in ('x','y'):
            for j in range(0,32,4):
                frame=np.zeros((H,W,3),np.uint8)
                if axis=='x':frame[:,1920+j:]=255
                else:frame[1088+j:]=255
                data=encode(frame,95)
                def get(z):return width(z[H//2,:,0] if axis=='x' else z[:,W//2,0])
                for key,(d,mode) in suite.cases.items():
                    result=suite.filter(cv.imdecode(data,dec[d]),d,mode)
                    after=cv.imdecode(encode(result),cv.IMREAD_COLOR)
                    assert after.shape==(H,W,3)
                    out.writerow([axis,j,key,get(result),get(after)])
    g=cv.getGaussianKernel(513,64,cv.CV_64F)
    print('discrete target step',width(255*np.cumsum(g)))
if __name__=='__main__':
    q=Suite();check_quality(q);edges(q);q.close()
