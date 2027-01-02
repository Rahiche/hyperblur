// SPDX-License-Identifier: MIT
#include "area.h"
#include <arm_neon.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <memory>
#include <cstdio>
#include <stdexcept>
#include "hyperblur.h"
namespace hb {
using F=float32x4_t;
using Byte=uint8_t;
using Steady=std::chrono::steady_clock;

struct Band {
 int y0,count;
 std::array<std::array<float,8>,32> weight{};
};

class Experiment {
 Precision q;
 int w,h,s,n,py;
 std::vector<Band> bands;
 float tap(int i,int y) const{
   const auto& t=q.project_y[i];
   int d=y-t.first;
   return unsigned(d)<t.weights.size()?t.weights[d]:0;
 }
 void init(){
  // Map each source row into its consecutive eight live destinations.
  for(int i=0;i<=n-8;++i){
    int lo=i==0?0:1+(i-1)*s, hi=i==n-8?h:std::min(h,1+i*s);
    if(lo>h)lo=h;
    Band b{lo,hi-lo};
    for(int y=lo;y<hi;++y){
       for(int k=0;k<8;++k)b.weight[y-lo][k]=tap(i+k,y);
    }
    bands.push_back(b);
  }
  // Last row may have contributions to extra guard knots.
  for(int i=0;i<n;++i){
     auto &t=q.project_y[i];
     for(int j=0;j<int(t.weights.size());++j){
        int y=j+t.first;
        int b= y==0?0:1+(y-1)/s;
        if((b>i||b+7<i)&&t.weights[j]!=0 && y!=h-1)throw std::runtime_error("bad band");
     }
  }
 }
 template<int M>
 inline void projectColumn(const Byte* src,int ss,float* dst){
   F v[8][M]={};
   for(int i=0;i<int(bands.size());++i){
      const Band& band=bands[i];
      const auto*p=src+ss*band.y0;
      for(int r=0;r<band.count;r++,p+=ss){
        auto a=vreinterpretq_s16_u16(vsubl_u8(vld1_u8(p),vdup_n_u8(128)));
        F in[M]={vcvtq_f32_s32(vmovl_s16(vget_low_s16(a))),vcvtq_f32_s32(vmovl_high_s16(a))};
        #pragma clang loop unroll(full)
        for(int k=0;k<8;++k)
         for(int z=0;z<M;++z)
          v[k][z]=vfmaq_n_f32(v[k][z],in[z],band.weight[r][k]);
      }
      for(int z=0;z<M;++z)vst1q_f32(dst+4*(i+py*z),v[0][z]);
      for(int k=0;k<7;k++)for(int z=0;z<M;z++)v[k][z]=v[k+1][z];
      for(int z=0;z<M;z++)v[7][z]=vdupq_n_f32(0);
   }
   for(int k=0;k<7;k++)for(int z=0;z<M;z++)
     vst1q_f32(dst+4*(n-7+k+py*z),v[k][z]);
 }
 void project(const Byte* src,int ss){
   auto* out=q.rows.data();
   for(int x=0;x+2<=w;x+=2)projectColumn<2>(src+4*x,ss,out+x*4*py);
   if(w&1){
     for(int i=0;i<n;i++)for(int c=0;c<4;c++){
       const auto& t=q.project_y[i];float v=0;
       for(int j=0;j<int(t.weights.size());j++)v=std::fma(t.weights[j],float(src[(j+t.first)*ss+4*(w-1)+c])-128.f,v);
       out[((w-1)*py+i)*4+c]=v;
     }
   }
   for(int i=1+(h-2)/s+8;i<n;i++){
      for(int x=0;x<(w&~1);x++)for(int z=0;z<4;z++)
        out[4*(x*py+i)+z]=(float(src[(h-1)*ss+x*4+z])-128.f)*tap(i,h-1);
   }
 }
 void originalProject(const Byte* src,int ss){
   int bytes=w*4;
   for (int i=0;i<n;++i){
      auto&t=q.project_y[i];
      auto*p=src+size_t(t.first)*ss;
      float*out=q.rows.data()+4*i;int j=bytes&~31;
      if(j)q.ops.project(p,ss,out,py,j,t);
      for(;j<bytes;j++){
        float v=0;
        for(size_t k=0;k<t.weights.size();++k)v+=t.weights[k]*(float(p[k*ss+j])-128);
        out[4*size_t(j/4)*py+j%4]=v;
      }
   }
 }
 void finalize(Byte* dst,int ds,bool edge){
   int bytes=w*4;
   for(int i=0;i<h;i++){
     auto*p=q.rows.data()+size_t(i/s+1)*bytes;
     auto*a=q.phases[i%s].weights.data();
     auto*out=dst+size_t(i)*ds;
     int j=bytes&~31;
     if(j)q.ops.pack(p,bytes,out,j,a);
     for(;j<bytes;j++){
       float v=0;
       for(int k=0;k<8;k++)v+=p[k*bytes+j]*a[k];
       out[j]=Byte(std::clamp(v+128.5f,0.f,255.f));
     }
   }
   if(!edge)return;
   auto*e=q.edges.data();
   std::copy_n(e,bytes,dst);
   std::copy_n(e+bytes,bytes,dst+size_t(h-1)*ds);
   e+=2*bytes;
   for(int i=0;i<h;++i){
    std::copy_n(e+4*i,4,dst+size_t(i)*ds);
    std::copy_n(e+4*h+4*i,4,dst+size_t(i)*ds+bytes-4);
   }
 }
 public:
 Experiment(int W,int H,int sigma):q(W,H,sigma),w(W),h(H),s(q.step),n(q.project_y.size()),py(q.py){init();}
 void apply(const Byte*src,int ss,Byte*dst,int ds,int mode,double*t=nullptr){
  auto prev=Steady::now();
  auto record=[&](int i){if(t){auto now=Steady::now();t[i]=std::chrono::duration<double,std::milli>(now-prev).count();prev=now;}};
  bool edge=!(mode&2);
  if(mode&1)project(src,ss);else originalProject(src,ss);
  record(0);
  q.ops.filter(q.rows.data(),py,q.grid.data(),q.px,q.blur_x);record(1);
  q.ops.filter(q.grid.data(),q.px,q.transposed.data(),py,q.blur_y);record(2);
  q.ops.filter(q.transposed.data(),py,q.rows.data(),w,q.expand_x);record(3);
  if(edge)q.perimeter(src,ss);record(4);
  finalize(dst,ds,edge);record(5);
 }
};
}
extern "C" {
void* build(int w,int h,int s){
 if(w<2||h<2||s<16||s>96)return nullptr;
 try{return new hb::Experiment(w,h,s);}catch(...){return nullptr;}
}
void release(void*p){delete (hb::Experiment*)p;}
void run(void*p,const uint8_t*x,int ss,uint8_t*y,int ds,int mode,double*t){((hb::Experiment*)p)->apply(x,ss,y,ds,mode,t);}
}
