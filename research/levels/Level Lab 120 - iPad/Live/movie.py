"""Generate a silent, time-expanded replay. The input files contain the device's
re-rendered poses in order. Their presentation times come only from the live run."""
from pathlib import Path
import subprocess as sp,csv,sys,functools,json,math
from PIL import Image,ImageDraw,ImageFont
from analyze import read
assert __debug__
folder=Path(sys.argv[1]); path=Path(sys.argv[2])
demo='--test' in sys.argv
poses=read(folder/'poses.csv')
events=read(folder/'frames.csv')
meta=(folder/'device.txt').read_text().splitlines()
pad = meta[0]=='iPad13,8'
assert demo or pad or (meta[0]=='iPhone17,1' and 'A18 Pro' in meta[1])
device = 'iPad Pro M1' if pad else 'iPhone 16 Pro'
def decoder(bits):
 src=folder/('poses%d.mp4'%bits)
 count=int(sp.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=nb_frames','-of','default=nokey=1:noprint_wrappers=1',src]))
 r=[q for q in poses if int(q['bits'])==bits]
 assert len(r)==count
 x=[a for a in events if a['block']==r[0]['section'] and float(a['presented'])>0 and float(a['elapsed'])<2.5]
 assert len(x)==count
 for i,(z,y) in enumerate(zip(x,r)):
  assert int(y['index'])==i and y['elapsed']==z['elapsed'] and y['presented']==z['presented']
 t=[float(row['presented'])-float(r[0]['presented']) for row in r]
 assert all(a<b for a,b in zip(t,t[1:]))
 p=sp.Popen(['ffmpeg','-v','error','-i',src,'-pix_fmt','rgb24','-f','rawvideo','-'],stdout=sp.PIPE)
 return dict(clock=t,p=p,idx=-1,fps=(count-1)/t[-1],row=x[0])
src=[decoder(b) for b in [13,0]]
s=src[0]['row']
assert (s['width'],s['gridW'])==(src[1]['row']['width'],src[1]['row']['gridW'])
W,H=1920,960
S=8;rate=60
mint='#70efc5';amber='#ffc177';soft='#a0b3c1';white='#f1f5fa';base='#0a111b'
@functools.lru_cache(None)
def font(size,style):
 f='/System/Library/Fonts/'
 if style=='mono':return ImageFont.truetype(f+'Menlo.ttc',size)
 return ImageFont.truetype(f+'Supplemental/Arial'+(' Bold' if style=='bold' else '')+'.ttf',size)
def text(d,x,y,label,sz,color=white,style='regular',right=False):
 d.text((x,y),str(label),fill=color,font=font(sz,style),anchor='rm' if right else 'lm')
def background():
 canvas=Image.new('RGB',(W,H),base);d=ImageDraw.Draw(canvas)
 text(d,36,40,'THREE FRAMES IN FLIGHT' if 'policy=standard' in (folder/'status.txt').read_text() else 'ONE FRAME IN FLIGHT',21,mint,'bold')
 text(d,966,40,device+'    ·    '+s['width']+' × '+s['height']+' output    ·    '+s['gridW']+' × '+s['gridH']+' grid' if not demo else 'LOCAL ENCODER TEST',22,soft,'regular',True)
 text(d,1880,40,'8× SLOW MOTION     /     120 Hz TARGET',22,white,'bold',True)
 d.line((36,78,1884,78),'#303e4c',2)
 for i,(z,color) in enumerate(zip(src,[amber,mint])):
  x=36+936*i
  text(d,x,134,'6 fields' if not i else '4 fields',47,color,'bold')
  text(d,x+188,137,'2 reads' if not i else '4 reads',29,soft)
  text(d,x+910,135,'%.2f fps'%z['fps'],45,white,'bold',True)
  text(d,x,722,'FRAME INTERVALS',18,soft,'bold')
  d.rounded_rectangle((x,755,x+910,882),radius=14,fill='#141e2a')
  t=z['clock']
  for j,(a,b) in enumerate(zip(t,t[1:])):
    dt=(b-a)*1000
    px=x+16+round(876*a/t[-1])
    d.line((px,862,px,max(764,862-4.85*dt)),fill=color if dt<=1250/120 else '#ff755c',width=2)
  d.line((x+12,822,x+895,822),'#c7cdd5')
 text(d,38,923,'Device-rendered replay using measured display times',21,soft)
 text(d,1880,923,'White line   8.33 ms       /       Coral   over 10.42 ms',21,soft,'regular',True)
 return canvas
bg=background()
duration=min(z['clock'][-1] for z in src)
N=math.floor(duration*rate*S)
encoder=sp.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(rate),'-i','-','-an','-c:v','libx264','-pix_fmt','yuv420p','-preset','veryfast','-crf','16','-threads','4','-movflags','+faststart',path],stdin=sp.PIPE)
for n in range(15 if demo else N):
 t=n/(S*rate)
 canvas=bg.copy();d=ImageDraw.Draw(canvas)
 for side,z in enumerate(src):
  x=36+936*side
  ts=z['clock']
  while z['idx']+1<len(ts) and ts[z['idx']+1]<=t+1e-10:
   raw=z['p'].stdout.read(960*540*3)
   assert len(raw)==960*540*3
   z['idx']+=1
   z['im']=Image.frombytes('RGB',(960,540),raw).resize((910,512),Image.Resampling.BILINEAR)
  canvas.paste(z['im'],(x,178))
  j=z['idx']
  gap=1000*(ts[min(j+1,len(ts)-1)]-ts[j])
  text(d,x+910,720,'FRAME %03d     %5.2f ms'%(j+1,gap),22,'#ff907d' if gap>1250/120 else white,'mono',True)
  px=x+16+round(876*t/ts[-1])
  d.line((px,761,px,875),fill='white',width=3)
 if n==min(11,N//2):canvas.save(path.with_suffix('.png'))
 encoder.stdin.write(canvas.tobytes())
encoder.stdin.close();assert encoder.wait()==0
for z in src:z['p'].stdout.read();assert z['p'].wait()==0
print('Replay',duration,'seconds source',N,'frames at 60 Hz, 8x slower',[(z['fps'],z['idx']) for z in src])
