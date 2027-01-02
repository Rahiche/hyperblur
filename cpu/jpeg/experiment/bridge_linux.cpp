#define HB_CPU_LIBRARY
#include "blur_cpu.cpp"
struct Bench {
  Pipeline p;
  Boxes b;
  Bench(int w,int h):p(w,h),b(w,h){}
};
extern "C" {
void* create(int w,int h){selfTest();return new Bench(w,h);}
void destroy(Bench* q){delete q;}
void hb(Bench *q,const Pixel* src,Pixel* dst,int mode){
  q->p.reduce(src,mode==0?complementary:dense);
  q->p.filter();q->p.draw<fit16>(dst);
}
void ref(int w,int h,const Pixel* src,float* out){
 constexpr int rad=256;
 double mass=0;float g[2*rad+1];
 for(int i=-rad;i<=rad;i++) mass+=exp(-.5*i*i/(64.*64.));
 for(int i=-rad;i<=rad;i++)g[i+rad]=exp(-.5*i*i/(64.*64.))/mass;
 Row line(w);
 for(int y=0;;y=std::min(y+31,h-1)){
    std::fill(line.begin(),line.end(),Color{});
    for(int i=-rad;i<=rad;i++){
      auto r=src+clamp(y+i,0,h-1)*w;
      for(int x=0;x<w;x++)line[x]+=load(r[x])*g[i+rad];
    }
    for(int x=0;;x=std::min(x+31,w-1)){
       Color v={};
       for(int i=-rad;i<=rad;i++)v+=line[clamp(x+i,0,w-1)]*g[i+rad];
       memcpy(out,&v,sizeof(v));out+=4;
       if(x==w-1)break;
    }
    if(y==h-1) break;
 }
}
}
