// Experimental dense multi-scale extension of the project's native RGBA8 CPU reference.
#define HB_CPU_LIBRARY
#include "blur_cpu.cpp"
#include <memory>
using namespace std;
struct Bank{
 int w,h,sigma,t,nx,ny,r;Row tiles,tmp,filtered,v;vector<float> a;vector<Color> wy;
 Bank(int w,int h,int sigma,int t,int mult=3):w(w),h(h),sigma(sigma),t(t),nx(w/t+4),ny(h/t+4),r((mult*sigma+t-1)/t),
   tiles(nx*ny),tmp(nx*ny),filtered(nx*ny),v(nx),a(r+1),wy(t){
  assert(w%t==0&&h%t==0&&sigma>=2*t);
  for(int i=0;i<t;i++)wy[i]=bspline((i+.5f)/t);
  double var=double(sigma)*sigma/(t*t)-5./12+1./(12*t*t);
  double mass[4]={},mu[4]={},second=0,spread=0;
  vector<double>q(r+1),d(r+1);
  for(int i=-r;i<=r;i++){double z=exp(-.5*i*i/var);int k=(i+4*r)%4;mass[k]+=z;mu[k]+=z*i*i;}
  for(int i=0;i<=r;i++){
    q[i]=exp(-.5*i*i/var)/(4*mass[i%4]);d[i]=i*i-mu[i%4]/mass[i%4];
    double z=q[i]*(i?2:1);second+=z*i*i;spread+=z*d[i]*d[i];
  }
  for(int i=0;i<=r;i++){a[i]=q[i]*(1+(var-second)/spread*d[i]);assert(a[i]>=0);}
  if(sigma==64&&t==32&&mult==3){auto old=residual();assert(equal(a.begin(),a.end(),old.begin()));}
 }
 template<int B,bool FP>void reduce(const void* input){
   int stride=w*B/t,rows=h*B/t;
   auto src=static_cast<const Pixel*>(input);
   auto fl=static_cast<const Color*>(input);
   for(int gy=0;gy<ny;gy++)for(int gx=0;gx<nx;gx++){
    int y=(gy-2)*B,x=(gx-2)*B;
    Color sum={};
    if(x<0||x>=stride||y<0||y>=rows){
      // Same source-clamped guards; constant axes need a single sample.
      int dy=(y<0||y>=rows)?1:B,dx=(x<0||x>=stride)?1:B;
      for(int j=0;j<dy;j++)for(int i=0;i<dx;i++){
        int k=clamp(y+j,0,rows-1)*stride+clamp(x+i,0,stride-1);
        sum+=FP?fl[k]:load(src[k]);
      }
      sum/=float(dx*dy);
    }else if constexpr(FP){
      for(int j=0;j<B;j++)for(int i=0;i<B;i++)sum+=fl[(y+j)*stride+x+i];
      sum*=1.f/(B*B);
    }else if constexpr(B==32){sum=denseTile(src+y*stride+x,stride);}
    else if constexpr(B>=4){
#if defined(__x86_64__)
      auto lo=_mm_setzero_si128(),hi=lo,z=lo;
      for(int j=0;j<B;j++){
       auto p=reinterpret_cast<const __m128i*>(src+(y+j)*stride+x);
       for(int k=0;k<B/4;k++){
        auto val=_mm_loadu_si128(p+k);
        lo=_mm_add_epi16(lo,_mm_unpacklo_epi8(val,z));hi=_mm_add_epi16(hi,_mm_unpackhi_epi8(val,z));
       }
      }
      sum=collapse(_mm_add_epi16(lo,hi),1.f/(B*B));
#else
      for(int j=0;j<B;j++)for(int i=0;i<B;i++)sum+=load(src[(y+j)*stride+x+i]);
      sum*=1.f/(B*B);
#endif
    }else{
      for(int j=0;j<B;j++)for(int i=0;i<B;i++)sum+=load(src[(y+j)*stride+x+i]);
      sum*=1.f/(B*B);
    }
    tiles[gy*nx+gx]=sum;
   }
 }
 void filter(){
   for(int j=0;j<ny;j++)for(int i=0;i<nx;i++){
    auto p=tiles.data()+j*nx;
    Color z=p[i]*a[0];
    for(int k=1;k<=r;k++)z+=(p[max(0,i-k)]+p[min(nx-1,i+k)])*a[k];
    tmp[j*nx+i]=z;
   }
   for(int j=0;j<ny;j++)for(int i=0;i<nx;i++){
    Color z=tmp[j*nx+i]*a[0];
    for(int k=1;k<=r;k++)z+=(tmp[max(0,j-k)*nx+i]+tmp[min(ny-1,j+k)*nx+i])*a[k];
    filtered[j*nx+i]=z;
   }
 }
 template<int N>static inline void rampN(Pixel* dst,decltype(knot(Color{})) x,decltype(knot(Color{})) y){
  if constexpr(N==16){ramp(dst,x,y);return;}
#if defined(__x86_64__)
  constexpr int shift=N==8?1:N==4?2:3;
  auto delta=_mm_slli_epi16(_mm_sub_epi16(y,x),shift);
  auto first=_mm_add_epi16(_mm_add_epi16(_mm_slli_epi16(x,5),delta),_mm_set1_epi16(128));
  auto p=_mm_unpacklo_epi64(first,_mm_add_epi16(first,_mm_slli_epi16(delta,1)));
  auto step=_mm_slli_epi16(delta,2);
  if constexpr(N==2)_mm_storel_epi64((__m128i*)dst,_mm_packus_epi16(_mm_srli_epi16(p,8),_mm_srli_epi16(p,8)));
  for(int i=0;i<N/4;i++){
   auto q=_mm_add_epi16(p,step);
   _mm_storeu_si128((__m128i*)dst+i,_mm_packus_epi16(_mm_srli_epi16(p,8),_mm_srli_epi16(q,8)));
   p=_mm_add_epi16(q,step);
  }
#else
  for(int i=0;i<N;i++)for(int k=0;k<4;k++)dst[i][k]=((2*N-1-2*i)*x[k]+(1+2*i)*y[k]+8*N)/(16*N);
#endif
 }
 template<int T,bool FP>void draw(void* out){
  constexpr int N=T/2;
  constexpr float c=1./48+1./(24*T*T);
  for(int y=0;y<h;y++){
   int j=y+N;auto p=filtered.data()+j/T*nx;Color b=wy[j%T];
   auto z=v.data();
   for(int i=0;i<nx;i++)z[i]=p[i]*b[0]+p[i+nx]*b[1]+p[i+2*nx]*b[2]+p[i+3*nx]*b[3];
   auto fix=[](Color val){if constexpr(FP)return val;else return knot(val);};
   auto start=fix((z[0]+z[3])*(1.f/48-c/2)+(z[1]+z[2])*(23.f/48+c/2));
   for(int x=0;x<w;x+=T,z++){
    auto mid=fix((z[1]+z[3])*(1.f/6-c)+z[2]*(2.f/3+2*c));
    auto end=fix((z[1]+z[4])*(1.f/48-c/2)+(z[2]+z[3])*(23.f/48+c/2));
    if constexpr(FP){
     auto dest=static_cast<Color*>(out)+y*w+x;
     for(int k=0;k<N;k++){
       float a=(k+.5f)/N;
       dest[k]=start+(mid-start)*a;dest[k+N]=mid+(end-mid)*a;
     }
    }else{
     auto dest=static_cast<Pixel*>(out)+y*w+x;
     rampN<N>(dest,start,mid);rampN<N>(dest+N,mid,end);
    }
    start=end;
   }
  }
 }
 template<bool FP>void run(const void*src,void*dst,int d){
   assert(t%d==0);
   switch(t/d){
    case 32:reduce<32,FP>(src);break;
    case 16:reduce<16,FP>(src);break;
    case 8:reduce<8,FP>(src);break;
    case 4:reduce<4,FP>(src);break;
    case 2:reduce<2,FP>(src);break;
    case 1:reduce<1,FP>(src);break;
    default:abort();
   }
   filter();
   switch(t){
    case 32:draw<32,FP>(dst);break;
    case 16:draw<16,FP>(dst);break;
    case 8:draw<8,FP>(dst);break;
    case 4:draw<4,FP>(dst);break;
    default:abort();
   }
 }
};
extern "C" {
Bank* plan(int w,int h,int sigma,int t,int mult){return new Bank(w,h,sigma,t,mult);}
void hb(Bank*b,const void*src,void*dst,int d,int fp){if(fp)b->run<true>(src,dst,d);else b->run<false>(src,dst,d);}
int verify(const Pixel*src,int w,int h){
 selfTest();Pipeline p(w,h);Bank b(w,h,64,32);
 Image dst(w*h),old(w*h);
 p.reduce(src,dense);p.filter();p.draw<fit16>(old.data());b.run<false>(src,dst.data(),1);
 return memcmp(dst.data(),old.data(),4*w*h)==0;
}
}
