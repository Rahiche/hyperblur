// Native single-threaded comparison filters. CImg is a separate download.
#define cimg_display 0
#include "CImg.h"
#include <vector>
#include <cmath>
#include <cstdint>
using namespace std;
extern "C" void recurse(float *src,int w,int h,float s,int kind){
 cimg_library::CImg<float> img(src,w,h,1,3,true);
 if(kind) img.deriche(s,0,'x',1).deriche(s,0,'y',1);
 else img.blur(s,1,true);
}
// Independent variance-compensated multirate control patterned after the
// ImageJ B2/Gaussian/B3 method. Integer-aligned grid and five-sigma support.
// Every vector has the four channels of one source pixel.
using V=float __attribute__((vector_size(16)));
using B=uint8_t __attribute__((vector_size(4),aligned(1)));
struct Row{int start;vector<float> w;};
struct Axis{
 int n,step,m;
 vector<Row> down,conv,up;
 static Row make(int n,int first,vector<double> w){
   int lo=clamp(first,0,n-1),hi=clamp(first+int(w.size())-1,0,n-1);
   Row out{lo,vector<float>(hi-lo+1)};
   double sum=0;for(double a:w)sum+=a;
   for(double a:w)out.w[clamp(first++,0,n-1)-lo]+=a/sum;
   return out;
 }
 Axis(int n,double s):n(n),step(int(s/4)),m((n+step-1)/step+6){
  double sd=sqrt(pow(s/step,2)-7./12);int g=ceil(5*sd),r=3*step/2;
  vector<double> a,b;
  for(int i=-r;i<=r;i++){
    double x=abs(i)/double(step);
    a.push_back(x<=.5?.75-x*x:.5*(1.5-x)*(1.5-x));
  }
  for(int i=-g;i<=g;i++)b.push_back(exp(-.5*pow(i/sd,2)));
  for(int j=0;j<m;j++){
    down.push_back(make(n,(j-3)*step-r,a));
    conv.push_back(make(m,j-g,b));
  }
  for(int j=0;j<n;j++){
    vector<double> z;
    for(int i=-1;i<=2;i++){
      double x=abs(i-double(j%step)/step);
      z.push_back(x<1?2./3-x*x+.5*x*x*x:pow(2-x,3)/6);
    }
    up.push_back(make(m,j/step+2,z));
  }
 }
 void apply(V *data,V *a,V *b){
   auto dot=[](const Row& r,V* p){
     V u={},v={},w={},z={};int j=0,n=r.w.size();p+=r.start;
     for(;j+3<n;j+=4){u+=p[j]*r.w[j];v+=p[j+1]*r.w[j+1];w+=p[j+2]*r.w[j+2];z+=p[j+3]*r.w[j+3];}
     for(;j<n;j++)u+=p[j]*r.w[j];return (u+v)+(w+z);
   };
   for(int j=0;j<m;j++)a[j]=dot(down[j],data);
   for(int j=0;j<m;j++)b[j]=dot(conv[j],a);
   for(int j=0;j<n;j++)data[j]=dot(up[j],b);
 }
};
struct Control{
 int w,h;
 Axis x,y;
 vector<V> buf,line,t,u;
 Control(int w,int h,double s):w(w),h(h),x(w,s),y(h,s),buf(w*h),line(max(w,h)),t(max(x.m,y.m)),u(t.size()){}
 void run(const B *in,B *out){
    for(int i=0;i<h;i++){
     V* p=buf.data()+i*w;
     for(int j=0;j<w;j++)p[j]=__builtin_convertvector(in[i*w+j],V);
     x.apply(p,t.data(),u.data());
    }
    for(int j=0;j<w;j++){
     for(int i=0;i<h;i++)line[i]=buf[i*w+j];
     y.apply(line.data(),t.data(),u.data());
     for(int i=0;i<h;i++){
       V v=line[i]+.5f;
       v=v>255.f?V{255,255,255,255}:v;
       out[i*w+j]=__builtin_convertvector(v,B);
     }
    }
 }
};
extern "C" Control *make(int w,int h,double s){return new Control(w,h,s);}
extern "C" void run(Control *c,const B *in,B *out){c->run(in,out);}
extern "C" void release_plan(Control *p){delete p;}
