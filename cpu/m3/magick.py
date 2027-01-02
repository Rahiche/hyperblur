from common import *
m=C.CDLL('./im/MagickWand/.libs/libMagickWand-7.Q16HDRI.dylib')
bind(m,'MagickWandGenesis',None)()
print(bind(m,'MagickGetVersion',S,V)(None),flush=True)
new=bind(m,'NewMagickWand',V)
free=bind(m,'DestroyMagickWand',V,V)
read=bind(m,'MagickConstituteImage',I,V,C.c_size_t,C.c_size_t,S,I,V)
blur=bind(m,'MagickBlurImage',I,V,D,D)
border=bind(m,'MagickSetImageVirtualPixelMethod',I,V,I)
write=bind(m,'MagickExportImagePixels',I,V,C.c_long,C.c_long,C.c_size_t,C.c_size_t,S,I,V)
def run(src):
 h,w,_=src.shape
 out=np.empty_like(src)
 q=new();assert read(q,w,h,b'RGBA',1,src.ctypes.data);border(q,3)
 t=time.perf_counter();tc=time.process_time()
 assert blur(q,0.,64.)
 dt=(time.perf_counter()-t)*1000;cpu=(time.process_time()-tc)*1000
 u=time.perf_counter();assert write(q,0,0,w,h,b'RGBA',1,out.ctypes.data)
 export=(time.perf_counter()-u)*1000;free(q)
 print('IM',w,dt,cpu,export,flush=True)
 return out,dt,cpu,export
if __name__=='__main__':
 width=edge(run(step(1152,256))[0]);print('edge',width,flush=True)
 for w in [3840,1920]:
  src=init(w,w*9//16)
  times=[];cpus=[];ex=[];quality=[]
  for i in [-1,0,1,2,3]:
   out,t,c,e=run(src[i])
   if i>=0:times.append(t);cpus.append(c);ex.append(e);quality.append(metric(out,i))
  Path(f'im-{w}.json').write_text(json.dumps(dict(method='ImageMagick',ms=times,cpu=cpus,export=ex,quality=quality,edge=width)))
