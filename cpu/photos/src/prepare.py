from shared import *
from multiprocessing import Pool
import zipfile
ref=bind(ct.CDLL('./oracle.so'),'reference',None,V,I,I,I,V,I,V,I,V)
def init():
 global z
 z=zipfile.ZipFile('div2k.zip')
def prep(pair):
 i,id=pair
 data=z.read(f'DIV2K_train_HR/{id:04d}.png')
 img=cv.imdecode(np.frombuffer(data,np.uint8),cv.IMREAD_COLOR)
 h,w=img.shape[:2]
 if h>w:img=cv.rotate(img,cv.ROTATE_90_CLOCKWISE)
 y,x=img.shape[:2]
 scale=max(W/x,H/y)
 # Keep aspect ratio, take a single central frame, preserve the real photo frequency content
 if scale>1:
  img=cv.resize(img,(math.ceil(x*scale),math.ceil(y*scale)),interpolation=cv.INTER_CUBIC)
 y,x=img.shape[:2];left=(x-W)//2;top=(y-H)//2
 img=np.ascontiguousarray(img[top:top+H,left:left+W])
 stream=enc(img,95);stream.tofile(f'data/{i}.jpg')
 a=cv.cvtColor(cv.imdecode(stream,cv.IMREAD_COLOR),cv.COLOR_BGR2BGRA)
 xs,ys=xy(i)
 for s in sigmas:
  target=np.empty((len(ys),len(xs),3),np.float64)
  ref(a.ctypes.data,W,H,s,xs.ctypes.data,len(xs),ys.ctypes.data,len(ys),target.ctypes.data)
  np.save(f'data/{i}-{s}.npy',target)
 return dict(index=i,split='cal' if i<30 else 'test',DIV2K=id,original_width=w,original_height=h,rotated=int(h>w),enlarged=int(scale>1),crop_x=left,crop_y=top,source_sha256=sha(data),input_bytes=len(stream),jpeg_sha256=sha(stream),xs=len(xs),ys=len(ys))
if __name__=='__main__':
 Path('data').mkdir(exist_ok=True)
 ids=random.Random(431706).sample(range(1,801),330)
 rows=[]
 with Pool(5,initializer=init) as pool:
  for r in pool.imap(prep,enumerate(ids)):
   rows.append(r)
   if len(rows)%50==0 or len(rows)==330:status('References',len(rows))
 assert len({r['jpeg_sha256'] for r in rows})==330
 write('manifest.csv',rows)
