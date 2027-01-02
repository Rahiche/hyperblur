from common import *
import cv2 as cv, hashlib
cv.ocl.setUseOpenCL(False)
cv.setNumThreads(0)
assert not cv.ocl.useOpenCL() and cv.getNumThreads()==1
W,H=3840,2160
scaled=bind(lib,'scaledHB',None,V,V,V,I,I)
photos=['Tokyo','Alpine']
filenames=['tokyo_neon.jpg','alpine_golden.jpg']
dec={1:cv.IMREAD_COLOR,2:cv.IMREAD_REDUCED_COLOR_2,4:cv.IMREAD_REDUCED_COLOR_4,8:cv.IMREAD_REDUCED_COLOR_8}
def encode(img,q=90):
    ok,data=cv.imencode('.jpg',img,[cv.IMWRITE_JPEG_QUALITY,q])
    assert ok
    return data
def digest(a):return hashlib.sha256(a).hexdigest()
def inputs():
    out=[]
    for photo,name in zip(photos,filenames):
        file=Path(photo+'-4k-q95.jpg')
        if not file.exists():
            a=cv.resize(cv.imread(name,cv.IMREAD_COLOR),(W,H),interpolation=cv.INTER_CUBIC)
            file.write_bytes(encode(a,95).tobytes())
        out.append(np.fromfile(file,np.uint8))
    assert all(len(x)>2000000 for x in out)
    return out

class Suite:
    def __init__(self):
        self.p=create(W,H)
        self.work={d:np.empty((H//d,W//d,4),np.uint8) for d in dec}
        self.rgba=np.empty((H,W,4),np.uint8)
        self.out=np.empty((H,W,3),np.uint8)
        self.small_guard=np.empty((137,242,3),np.uint8)
        self.filtered_guard=np.empty_like(self.small_guard)
        self.reduce24=np.empty((90,160,3),np.uint8)
        self.temp24=np.empty_like(self.reduce24)
        self.s24=math.sqrt((64/24)**2-.25)
        self.reduce16=np.empty((135,240,3),np.uint8)
        self.temp16=np.empty_like(self.reduce16)
        self.s16=math.sqrt(16-.25)
        self.t16=cv.getGaussianKernel(33,self.s16,cv.CV_32F)
        self.t8=cv.getGaussianKernel(65,math.sqrt(64-.25),cv.CV_32F)
        self.cases={
            'HB-full':(1,'prior'), 'HB-full-packed':(1,'packed'), 'HB2':(2,'packed'), 'HB4':(4,'packed'), 'HB8':(8,'packed'),
            'HB8-convert':(8,'roundtrip'), 'HB8-bgra':(8,'bgra'),
            'CV8':(8,'previous'), 'CV8-area2':(8,'area2'),
            'CV8-area2-sep':(8,'sep2'), 'CV8-sep':(8,'sep'),
            'CV8-area2-guard':(8,'guard'), 'CV8-area3':(8,'area3')}
    def close(self):
        destroy(self.p)
    def filter(self,src,d,mode):
        if mode in ['prior','packed','roundtrip','bgra']:
            x=cv.cvtColor(src,cv.COLOR_BGR2BGRA,dst=self.work[d])
            if mode=='prior':
                hb(self.p,x.ctypes.data,self.rgba.ctypes.data,1)
            elif mode=='packed':
                scaled(self.p,x.ctypes.data,self.out.ctypes.data,d,1)
                return self.out
            else:
                scaled(self.p,x.ctypes.data,self.rgba.ctypes.data,d,0)
                if mode=='bgra':return self.rgba
            return cv.cvtColor(self.rgba,cv.COLOR_BGRA2BGR,dst=self.out)
        if mode=='previous':
            b=cv.GaussianBlur(src,(0,0),math.sqrt(64-.25),borderType=cv.BORDER_REPLICATE)
        elif mode=='area3':
            a=cv.resize(src,(160,90),dst=self.reduce24,interpolation=cv.INTER_AREA)
            b=cv.GaussianBlur(a,(0,0),self.s24,dst=self.temp24,borderType=cv.BORDER_REPLICATE)
        elif mode=='guard':
            # Use the scaled JPEG's actual border in a one-cell guard around the extra reduction.
            a=self.small_guard
            cv.resize(src,(240,135),dst=a[1:-1,1:-1],interpolation=cv.INTER_AREA)
            for j in (0,-1):
                a[j,1:-1]=cv.resize(src[j][None],(240,1),interpolation=cv.INTER_AREA)[0]
                a[1:-1,j]=cv.resize(src[:,:1] if j==0 else src[:,-1:],(1,135),interpolation=cv.INTER_AREA)[:,0]
                a[j,0]=src[j,0];a[j,-1]=src[j,-1]
            b=cv.sepFilter2D(a,-1,self.t16,self.t16,dst=self.filtered_guard,borderType=cv.BORDER_REPLICATE)[1:-1,1:-1]
        elif mode=='sep':
            b=cv.sepFilter2D(src,-1,self.t8,self.t8,borderType=cv.BORDER_REPLICATE)
        else:
            a=cv.resize(src,(240,135),dst=self.reduce16,interpolation=cv.INTER_AREA)
            if mode=='area2':
                b=cv.GaussianBlur(a,(0,0),self.s16,dst=self.temp16,borderType=cv.BORDER_REPLICATE)
            elif mode=='sep2':
                b=cv.sepFilter2D(a,-1,self.t16,self.t16,dst=self.temp16,borderType=cv.BORDER_REPLICATE)
            else:raise ValueError(mode)
        return cv.resize(b,(W,H),dst=self.out,interpolation=cv.INTER_LINEAR)
    def time_one(self,data,case):
        d,mode=self.cases[case]
        t=time.perf_counter_ns()
        src=cv.imdecode(data,dec[d])
        t1=time.perf_counter_ns()
        dst=self.filter(src,d,mode)
        t2=time.perf_counter_ns()
        result=encode(dst)
        t3=time.perf_counter_ns()
        assert src.shape==(H//d,W//d,3) and dst.shape[:2]==(H,W)
        return result,[(t3-t)/1e6,(t1-t)/1e6,(t2-t1)/1e6,(t3-t2)/1e6]
