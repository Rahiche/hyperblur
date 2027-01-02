#include <algorithm>
#include <cmath>
#include <vector>
#include <cstdint>
using namespace std;
// Evaluate a sampled separable convolution in double precision without resizing.
// All source pixels out to 5 sigma contribute. Source edge replication.
extern "C" void reference(const uint8_t* rgba,int w,int h,int sigma,int *xs,int nx,int *ys,int ny,double* out) {
 int r=sigma*5; vector<double> g(2*r+1); double mass=0;
 for(int i=-r;i<=r;i++){g[r+i]=exp(-0.5*i*i/(sigma*sigma));mass+=g[r+i];}
 for(auto &v:g)v/=mass;
 vector<double> row(w*4);
 for(int j=0;j<ny;j++){
   fill(row.begin(),row.end(),0.);
   for(int dy=-r;dy<=r;dy++){
     const auto* p=rgba+clamp(ys[j]+dy,0,h-1)*w*4;
     const double a=g[r+dy];
     for(int k=0;k<w*4;k++)row[k]+=a*p[k];
   }
   for(int i=0;i<nx;i++){
     double sum[4]={};
     for(int dx=-r;dx<=r;dx++){
       auto p=&row[4*clamp(xs[i]+dx,0,w-1)];double a=g[r+dx];
       for(int c=0;c<4;c++)sum[c]+=a*p[c];
     }
     for(int k=0;k<3;k++)*out++=sum[k];
   }
 }
}
