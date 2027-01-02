from pathlib import Path
import sys
d=Path(sys.argv[1])
p=Path('spline.h')
a=(d/'spline_v4.h').read_text().replace('for(int j=0;j<7;j++)for(int i=-R','for(int j=0;j<=N;j++)for(int i=-R')
a=a.replace('for(int t=-r.center;t<=r.center;t++)g-=', 'for(int t=std::max(-r.center,i/4-R/4-2);t<=std::min(r.center,i/4+R/4+2);t++)g-=')
a=a.replace(' double error;',' double error=0;')
# fair variance-only control for the same integer analysis and spacing
a=a.replace(' int w,h,s,sigma,nx,ny,px,py;', ' int w,h,s,sigma,nx,ny,px,py; bool variance;')
a=a.replace('int T,int S,int kx,int ky):','int T,int S,int kx,int ky,bool simple=false):').replace('py(pitch(ny)),line','py(pitch(ny)),variance(simple),line')
a=a.replace('    auto fill=[&]', '''    if(variance)for(int phase:{0,4}){
      auto&v=z[phase/4];
      double tot=0, var=sigma*sigma-N*(64.-1)/12;
      for(int i=0;i<len;i++){
        double x=(i-m)*8-phase;
        v[i]=float(std::abs(x)<=5*sigma?std::exp(-.5*x*x/var):0.);
        tot+=v[i];
      }
      for(auto&a:v)a/=tot;
    }
    auto fill=[&]''')
a=a.replace('    init8(kx,ky);temp.resize(4*py*px8);bx=axis(nx,kx,a);by=axis(ny,ky,a);','''    init8(kx,ky);temp.resize(4*py*px8);
    if(variance){
       auto y=a;
       double total=0, var=sigma*sigma-N*(16.-1)/12;
       for(int i=0;i<(int)y.size();i++){
          double x=4*(i-int(y.size()/2));
          y[i]=std::abs(x)<=5*sigma?std::exp(-.5*x*x/var):0.;
          total+=y[i];
       }
       for(auto&b:y)b/=total;
       bx=axis(nx,kx,y);by=axis(ny,ky,y);
    }else{bx=axis(nx,kx,a);by=axis(ny,ky,a);}''')
p.write_text(a)
p=Path('experiment.cpp')
a=(d/'exp_v4.cpp').read_text().replace(' void perimeter(const Byte*src,int ss){',' void perimeter(const Byte*src,int ss,double tolerance=.001){').replace('-.5)<.001){','-.5)<tolerance){',1)
a=a.replace('    int r=int(q.kernel.size())/2;\n    auto *k=q.kernel.data()+r;','    int r=int(q.kernel.size())/2;\n    auto *k=q.kernel.data()+r;')
a=a.replace('             double eps;', '''             if(++edgeQueries>64+(w+h)/16){denseEdge=true;perimeter(src,ss);return;}
             double eps;''').replace('               int first=std::max(0,i-r),last=', '               ++edgeDirect;\n               int first=std::max(0,i-r),last=')
a=a.replace('     int x=0;\n      if(n==P){','''     int x=0;
      if constexpr(extra>=0){
        if(budget<=0){
          for(;x+16<=pitch;x+=16){
            if(n==P)packBlock<P,false>(a,pitch,b,ds,x,k);
            else packBlock<1,false>(a,pitch,b,ds,x,k);
          }
        }
      }
      if(n==P){''')
a=a.replace(' int refine=0; int budget=0;', ' int refine=0; int budget=0;')
a=a.replace('template<int P,bool check>\n void packBlock', 'template<int P,bool check>\n void packBlock')
# support shortened control threshold and lock method / preallocate on plan creation
a=a.replace(' Experiment(int W,int H,int sigma):',''' int edgeQueries=0,edgeDirect=0;bool denseEdge=false;
 int mode;
 void stats(int*p){
   p[0]=edgeQueries;p[1]=edgeDirect;p[2]=denseEdge;
   p[3]=(mode&(4096|1024))?w*h/1024+80-budget:0;
   p[4]=(mode&(4096|1024))&&budget==0;
 }
 Experiment(int W,int H,int sigma,int flags):''')
a=a.replace('profile.resize(std::max(w,h));}', '''profile.resize(std::max(w,h));
 mode=flags;
 if(mode&16){
   if(mode&32){coarse=std::make_unique<Spline<4>>(w,h,s,sigma,q.blur_x.size(),n);coarse->reserve(q.px);}
   else{dual=std::make_unique<Spline<6>>(w,h,s,sigma,q.blur_x.size(),n,mode&16384);dual->reserve(q.px);}
 }
 }''')
a=a.replace('void apply(const Byte*src,int ss,Byte*dst,int ds,int mode,double*t=nullptr){','''void apply(const Byte*src,int ss,Byte*dst,int ds,double*t=nullptr){
  edgeQueries=edgeDirect=0;denseEdge=false;''')
import re
a=re.sub(r'if\(!coarse\)\{coarse=.*?;\}', '',a)
a=re.sub(r'if\(!dual\)\{dual=.*?;\}', '',a)
a=a.replace('else if(mode&4)perimeter(src,ss);','else if(mode&4)perimeter(src,ss,(mode&8192)?.000125:.001);')
a=a[:a.index('extern "C"')] + '''
// The flags are private. The C ABI accepts only named and tested paths.
extern "C" {
void* build(int w,int h,int s,int id){
 if(w<2||h<2||w>8192||h>8192||s<16||s>96||s%16)return nullptr;
 const int wide=s>=32?512:0;
 constexpr int project=1, bare=2, vectorEdge=4, filter16=8,
         spline=16, low=32, screen=64, pack4=128,
         slow=1024, three=2048, gate=4096, thin=8192, variance=16384;
 const int stream=project|pack4|(s>=64?filter16:0);
 const int main=spline|screen|pack4|wide;
 const int options[]={stream|vectorEdge,stream|vectorEdge|thin,stream|bare,
  main,main|gate,main|gate|three,main|slow,main|variance,
  main|low,spline|screen|pack4|512,spline|screen|pack4,
  spline|pack4|wide|vectorEdge, spline|pack4|wide|bare};
 if(id<0||id>=int(sizeof(options)/sizeof(int)))return nullptr;
 try{return new hb::Experiment(w,h,s,options[id]);}catch(...){return nullptr;}
}
void release(void*p){delete (hb::Experiment*)p;}
void run(void*p,const uint8_t*x,int ss,uint8_t*y,int ds,double*t){((hb::Experiment*)p)->apply(x,ss,y,ds,t);}
void counters(void*p,int*x){((hb::Experiment*)p)->stats(x);}
}
'''
p.write_text(a)
