// A conversion control. The original HyperBlur Pipeline below is compiled unchanged.
#define HB_CPU_LIBRARY
#include "blur_cpu.cpp"
extern "C" {
void normalize4(const unsigned char *__restrict src, float *__restrict dst,int size){
 for(int i=0;i<size;i++)dst[i]=src[i]/255.f;
}
Pipeline *make_target(int w,int h){return new Pipeline(w,h);}
void original(Pipeline *p,const Pixel *src,Pixel *dst){
 p->reduce(src,dense);p->filter();p->draw<fit16>(dst);
}
}
