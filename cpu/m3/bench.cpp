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
void gen(int w,int h,int index,Pixel* dst){
  auto v=(index<2)?photo(index?"alpine_golden.jpg":"tokyo_neon.jpg",w,h):scene(w,h,index==2?0:9,index==2?0:5);
  memcpy(dst,v.data(),4*w*h);
}
void hb(Bench *q,const Pixel* src,Pixel* dst,int mode){
  q->p.reduce(src,mode==0?complementary:dense);
  q->p.filter();q->p.draw<fit16>(dst);
}
void vi(Bench *q,Pixel* in,Pixel* out){
 auto &b=q->b;
 vImage_Buffer x={in,b.h,b.w,b.w*4}, y={out,b.h,b.w,b.w*4}, z={b.intermediate.data(),b.h,b.w,b.w*4};
 for(int k=0;k<3;k++){
   int r=k==1?129:127;
   assert(!vImageBoxConvolve_ARGB8888(k==0?&x:k==1?&y:&z,k==1?&z:&y,b.scratch.data(),0,0,r,r,nullptr,Boxes::flags));
 }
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
