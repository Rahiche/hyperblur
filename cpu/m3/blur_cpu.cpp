// CPU-only RGBA8 comparison for Apple Silicon and x86-64, sigma 64, S=32.
#if defined(__x86_64__)
#include <immintrin.h>
#else
#include <Accelerate/Accelerate.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <arm_neon.h>
#endif

#include <algorithm>
#include <array>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <random>
#include <vector>

using Pixel = uint8_t __attribute__((ext_vector_type(4)));
using Color = float __attribute__((ext_vector_type(4)));
using Image = std::vector<Pixel>;
using Row = std::vector<Color>;
using Clock = std::chrono::steady_clock;
using std::clamp;

enum Sample { complementary, reverse4, dense };
enum Output { field, cubic, plain16, fit16 };
struct Method { const char *label; Sample sample; Output output; };

constexpr Method methods[] = {
    {"comp_field",complementary,field}, {"rev_field",reverse4,field}, {"dense_field",dense,field},
    {"comp_cubic",complementary,cubic}, {"comp_plain",complementary,plain16},
    {"comp_fit",complementary,fit16}, {"rev_fit",reverse4,fit16}, {"dense_fit",dense,fit16},
};
constexpr int boxIndex = std::size(methods);
constexpr int S=32, guard=2, R=6;
constexpr double variance=4.-5./12+1./(12*S*S);
constexpr double correction=1./48+1./(24*S*S);
static_assert(sizeof(Pixel)==4);

// Same radius-six, four-residue correction as the GPU study.
std::array<float,R+1> residual(){
    double mass[4]={}, mu[4]={}, q[R+1], delta[R+1], second=0, spread=0;
    for(int i=-R;i<=R;i++){
        double w=std::exp(-0.5*i*i/variance);
        int r=(i+8)%4;
        mass[r]+=w;
        mu[r]+=w*i*i;
    }
    std::array<float,R+1> result;
    for(int i=0;i<=R;i++){
        q[i]=std::exp(-0.5*i*i/variance)/(4*mass[i%4]);
        delta[i]=i*i-mu[i%4]/mass[i%4];
        double w=q[i]*(i?2:1);
        second+=w*i*i;
        spread+=w*delta[i]*delta[i];
    }
    for(int i=0;i<=R;i++)
        result[i]=q[i]*(1+(variance-second)/spread*delta[i]);
    return result;
}

Color bspline(float t){
    float a=1-t;
    return Color{a*a*a,4-6*t*t+3*t*t*t,4-6*a*a+3*a*a*a,t*t*t}/6.f;
}

inline Color load(Pixel p){ return __builtin_convertvector(p,Color); }

#if defined(__x86_64__)
#include "x86.hpp"
#else
inline Color collapse(uint16x8_t v, float norm){
    auto sum=vaddl_u16(vget_low_u16(v),vget_high_u16(v));
    return vcvtq_f32_u32(sum)*norm;
}

inline Color sparseTile(const Pixel *p, int w, const int *offset){
    uint16x8_t a={},b={};
    for(int i=0;i<16;i++){
        auto src=reinterpret_cast<const uint8_t *>(p+offset[i]);
        a=vaddw_u8(a,vld1_u8(src));
        b=vaddw_u8(b,vld1_u8(src+4*w));
    }
    return collapse(a+b,1.f/64);
}

inline Color denseTile(const Pixel *p, int w){
    // Each lane receives 128 bytes per accumulator, sum <= 32640.
    uint16x8_t a={},b={},c={},d={};
    for(int y=0;y<S;y++){
        auto row=reinterpret_cast<const uint8_t *>(p+y*w);
        for(int x=0;x<128;x+=32){
            uint8x16_t lo=vld1q_u8(row+x), hi=vld1q_u8(row+x+16);
            a=vaddw_u8(a,vget_low_u8(lo));
            b=vaddw_high_u8(b,lo);
            c=vaddw_u8(c,vget_low_u8(hi));
            d=vaddw_high_u8(d,hi);
        }
    }
    return collapse(a+b,1.f/1024)+collapse(c+d,1.f/1024);
}

inline uint16x4_t knot(Color c){
    return vmovn_u32(vcvtnq_u32_f32(c*8.f));
}

// Q3 endpoints. For pixel i the unrounded weights are 31-2*i and 1+2*i.
// Compute two consecutive RGBA colors in a single register, advance by
// 2 pixels per add. Intermediates may wrap modulo 65536. The numerator
// of each final lane, including the rounding bias, lies in [128,65408].
inline void ramp(Pixel *dst, uint16x4_t a, uint16x4_t b){
    uint16x4_t delta=b-a, first=vshl_n_u16(a,5)+delta+128;
    uint16x8_t p=vcombine_u16(first,first+delta*2);
    uint16x8_t step=vcombine_u16(delta,delta)*4;
    auto out=reinterpret_cast<uint8_t *>(dst);
    for(int i=0;i<4;i++){
        auto q=p+step;
        vst1q_u8(out+16*i,vshrn_high_n_u16(vshrn_n_u16(p,8),q,8));
        p=q+step;
    }
}

inline Pixel pixel(Color c){ return __builtin_convertvector(vcvtnq_u32_f32(c),Pixel); }
inline uint16x4_t endpoint(int v){ return vdup_n_u16(v*8); }
#endif

struct Pipeline {
    int w,h,nx,ny;
    Row tiles,temp,filtered,vertical;
    int offsets[2][16][16];
    std::array<float,R+1> taps=residual();
    Color weights[S];

    Pipeline(int w,int h): w(w),h(h),nx(w/S+2*guard),ny((h+S-1)/S+2*guard),
        tiles(nx*ny),temp(nx*ny),filtered(nx*ny),vertical(nx){
        assert(w%S==0 && h>=S);
        for(int i=0;i<S;i++) weights[i]=bspline((i+.5f)/S);
        for(int m=0;m<2;m++) for(int s=0;s<16;s++) for(int i=0;i<16;i++){
            int j=__builtin_bitreverse32(unsigned(i))>>28;
            if(m==complementary && (__builtin_popcount(i)&1)) j^=15;
            offsets[m][s][i]=2*i*w+2*(j^s);
        }
    }

    Color border(const Pixel *src, int x, int y, Sample rule, const int *offset) const {
        Color sum={};
        // Outside the image, source clamping leaves at most one varying axis.
        // Every rule has exact marginals, so no quadrature is needed there.
        if(x<0 || x>=w){
            for(int k=0;k<S;k++) sum+=load(src[clamp(y+k,0,h-1)*w+clamp(x,0,w-1)]);
            return sum*(1.f/S);
        }
        if(y<0 || y>=h){
            for(int k=0;k<S;k++) sum+=load(src[clamp(y,0,h-1)*w+x+k]);
            return sum*(1.f/S);
        }
        // The last tile may extend below the image.
        if(rule==dense){
            for(int j=0;j<S;j++) for(int i=0;i<S;i++)
                sum+=load(src[std::min(y+j,h-1)*w+x+i]);
            return sum*(1.f/(S*S));
        }
        for(int i=0;i<16;i++) for(int dy=0;dy<2;dy++){
            const Pixel *p=src+std::min(y+2*i+dy,h-1)*w+x+(offset[i]-2*i*w);
            sum+=load(p[0])+load(p[1]);
        }
        return sum*(1.f/64);
    }

    void reduce(const Pixel *src, Sample rule){
        for(int j=0;j<ny;j++){
            int gy=j-guard,y=gy*S;
            for(int i=0;i<nx;i++){
                int gx=i-guard,x=gx*S;
                int phase=(gx&3)*4+(gy&3);
                const int *offset=offsets[rule==reverse4][phase];
                Color c;
                if(y<0 || y+S>h || x<0 || x>=w) c=border(src,x,y,rule,offset);
                else if(rule==dense) c=denseTile(src+y*w+x,w);
                else c=sparseTile(src+y*w+x,w,offset);
                tiles[j*nx+i]=c;
            }
        }
    }

    void filter(){
        for(int j=0;j<ny;j++) for(int i=0;i<nx;i++){
            auto row=tiles.data()+j*nx;
            Color sum=row[i]*taps[0];
            for(int k=1;k<=R;k++)
                sum+=(row[std::max(0,i-k)]+row[std::min(nx-1,i+k)])*taps[k];
            temp[j*nx+i]=sum;
        }
        for(int j=0;j<ny;j++) for(int i=0;i<nx;i++){
            Color sum=temp[j*nx+i]*taps[0];
            for(int k=1;k<=R;k++)
                sum+=(temp[std::max(0,j-k)*nx+i]+temp[std::min(ny-1,j+k)*nx+i])*taps[k];
            filtered[j*nx+i]=sum;
        }
    }

    template<Output mode>
    void draw(Pixel *dst){
        for(int y=0;y<h;y++,dst+=w){
            int t=y+16;
            const Color *r=filtered.data()+(t/S)*nx;
            Color wy=weights[t%S];
            for(int i=0;i<nx;i++)
                vertical[i]=r[i]*wy[0]+r[i+nx]*wy[1]+r[i+2*nx]*wy[2]+r[i+3*nx]*wy[3];
            auto v=vertical.data();
            if constexpr(mode==cubic){
                for(int x=0;x<w;x++){
                    int j=(x+16)/S;
                    Color wx=weights[(x+16)%S];
                    Color p=v[j]*wx[0]+v[j+1]*wx[1]+v[j+2]*wx[2]+v[j+3]*wx[3];
                    dst[x]=pixel(p);
                }
            } else {
                constexpr float c=mode==fit16 ? correction : 0.;
                auto start=knot((v[0]+v[3])*(1.f/48-c/2)+(v[1]+v[2])*(23.f/48+c/2));
                for(int x=0;x<w;x+=S,v++){
                    auto mid=knot((v[1]+v[3])*(1.f/6-c)+v[2]*(2.f/3+2*c));
                    auto end=knot((v[1]+v[4])*(1.f/48-c/2)+(v[2]+v[3])*(23.f/48+c/2));
                    ramp(dst+x,start,mid);
                    ramp(dst+x+16,mid,end);
                    start=end;
                }
            }
        }
    }

    void run(const Image &src, Image &dst, Method m){
        reduce(src.data(),m.sample);
        filter();
        switch(m.output){
            case cubic: draw<cubic>(dst.data()); break;
            case plain16: draw<plain16>(dst.data()); break;
            case fit16: draw<fit16>(dst.data()); break;
            case field: break;
        }
    }
};

#if !defined(__x86_64__)
struct Boxes {
    size_t w,h;
    Image intermediate;
    std::vector<uint8_t> scratch;
    static constexpr vImage_Flags flags=kvImageEdgeExtend|kvImageDoNotTile;
    Boxes(int w,int h):w(w),h(h),intermediate(w*h){
        vImage_Buffer b={intermediate.data(),this->h,this->w,this->w*4};
        for(int k:{127,129}){
            auto n=vImageBoxConvolve_ARGB8888(&b,&b,nullptr,0,0,k,k,nullptr,
                                             flags|kvImageGetTempBufferSize);
            assert(n>=0);
            if(size_t(n)>scratch.size()) scratch.resize(n);
        }
    }
    void run(const Image &src,Image &dst){
        vImage_Buffer a={const_cast<Pixel *>(src.data()),h,w,w*4};
        vImage_Buffer b={dst.data(),h,w,w*4};
        vImage_Buffer c={intermediate.data(),h,w,w*4};
        auto box=[&](vImage_Buffer &in,vImage_Buffer &out,int k){
            if(vImageBoxConvolve_ARGB8888(&in,&out,scratch.data(),0,0,k,k,nullptr,flags))
                std::abort();
        };
        box(a,b,127); box(b,c,129); box(c,b,127);
    }
};

Image photo(const char *name,int w,int h){
    auto url=CFURLCreateFromFileSystemRepresentation(nullptr,(const UInt8 *)name,strlen(name),false);
    auto src=CGImageSourceCreateWithURL(url,nullptr);
    if(!src){ std::fprintf(stderr,"Run from benchmarks/cpu. Missing %s\n",name); std::exit(2); }
    auto image=CGImageSourceCreateImageAtIndex(src,0,nullptr);
    auto cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    Image buf(w*h);
    auto ctx=CGBitmapContextCreate(buf.data(),w,h,8,w*4,cs,
                                   kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
    CGContextRelease(ctx); CGImageRelease(image); CGColorSpaceRelease(cs);
    CFRelease(src); CFRelease(url);
    return buf;
}

constexpr const char *names[]={"tokyo","alpine","ui","ui_shift"};
constexpr const char *boxesLabel="vimage_3box";
#endif

Image scene(int w,int h,int dx,int dy){
    Image buf(w*h);
    for(int j=0;j<h;j++) for(int i=0;i<w;i++){
        int x=i+dx,y=j+dy;
        Pixel c={uint8_t(40+100*x/w),uint8_t(45+120*y/h),150,255};
        if(x<w/2 && y<h/2){
            c=Pixel{20,25,42,255};
            if((x%53==0 || y%32==0) || (y%16<3 && (x/3)%5)) c=Pixel{248,248,248,255};
        } else if(x>w*2/3 && y>h*2/3){
            uint8_t v=((x/2+y/2)&1)?245:10;
            c=Pixel{v,v,v,255};
        } else if(std::hypot(x-.55*w,y-.55*h)<.2*h){
            c=Pixel{255,130,12,255};
        }
        buf[j*w+i]=c;
    }
    return buf;
}

std::vector<Image> inputs(int w,int h){
    std::vector<Image> src;
#if defined(__x86_64__)
    src.push_back(procedural(w,h,false));
    src.push_back(procedural(w,h,true));
#else
    src.push_back(photo("../../apps/flutter_demo/assets/images/tokyo_neon.jpg",w,h));
    src.push_back(photo("../../apps/flutter_demo/assets/images/alpine_golden.jpg",w,h));
#endif
    src.push_back(scene(w,h,0,0));
    src.push_back(scene(w,h,9,5));
    return src;
}

const char *label(int m){ return m==boxIndex?boxesLabel:methods[m].label; }
volatile unsigned checksum=0;
void timing(int w,int h,int run){
    Pipeline p(w,h);
    Boxes boxes(w,h);
    auto src=inputs(w,h);
    Image dst(w*h);
    std::array<int,boxIndex+1> order;
    for(int i=0;i<=boxIndex;i++) order[i]=i;
    std::mt19937 rng(2718+run);
    for(int i=-8;i<40;i++){
        std::shuffle(order.begin(),order.end(),rng);
        for(auto m:order){
            const Image &in=src[(i+8)%4];
            auto start=Clock::now();
            if(m==boxIndex) boxes.run(in,dst);
            else p.run(in,dst,methods[m]);
            double ms=std::chrono::duration<double,std::milli>(Clock::now()-start).count();
            if(m<boxIndex && methods[m].output==field) checksum+=unsigned(p.filtered[(i+8)*13][1]);
            else checksum+=dst[(i+8)*20011][1];
            if(i>=0) std::printf("%d,%d,%d,%s,%d,%s,%.6f\n",run,w,h,label(m),i,names[i%4],ms);
        }
    }
}

// Compare all combinations of every 31st x/y and the last row and column.
struct RefPoint { int index; Color value; };
std::vector<RefPoint> reference(const Image &img,int w,int h){
    auto positions=[](int n){
        std::vector<int> indices;
        for(int i=0;i<n-1;i+=31) indices.push_back(i);
        indices.push_back(n-1);
        return indices;
    };
    std::vector<RefPoint> pts;
    double total=0;
    float g[385];
    for(int j=-192;j<=192;j++) total+=std::exp(-.5*j*j/(64*64));
    for(int j=-192;j<=192;j++) g[j+192]=std::exp(-.5*j*j/(64*64))/total;
    Row row(w);
    for(int y:positions(h)){
        std::fill(row.begin(),row.end(),Color{});
        for(int j=-192;j<=192;j++){
            auto pixels=img.data()+clamp(y+j,0,h-1)*w;
            for(int x=0;x<w;x++) row[x]+=load(pixels[x])*g[j+192];
        }
        for(int x:positions(w)){
            Color v={};
            for(int i=-192;i<=192;i++) v+=row[clamp(x+i,0,w-1)]*g[i+192];
            pts.push_back({y*w+x,v});
        }
    }
    return pts;
}

void quality(int w,int h){
    Pipeline p(w,h);
    Boxes boxes(w,h);
    auto src=inputs(w,h);
    Image dst(w*h),cubicOutput(w*h);
    for(int f=0;f<4;f++){
        auto ref=reference(src[f],w,h);
        p.run(src[f],cubicOutput,methods[3]);
        for(int m=3;m<=boxIndex;m++){
            if(m==boxIndex) boxes.run(src[f],dst);
            else p.run(src[f],dst,methods[m]);
            double err=0,peak=0;
            for(auto point:ref){
                auto d=load(dst[point.index])-point.value;
                for(int c=0;c<3;c++){
                    err+=d[c]*d[c];
                    peak=std::max(peak,double(std::abs(d[c])));
                }
            }
            int step=0,dev=0;
            double sq=0;
            for(int j=0;j<h;j++) for(int i=0;i<w;i++){
                int a=j*w+i;
                for(int c=0;c<3;c++){
                    int delta=dst[a][c]-cubicOutput[a][c];
                    dev=std::max(dev,std::abs(delta));
                    sq+=delta*delta;
                    if(i) step=std::max(step,std::abs(dst[a][c]-dst[a-1][c]));
                    if(j) step=std::max(step,std::abs(dst[a][c]-dst[a-w][c]));
                }
            }
            std::printf("%d,%d,%s,%s,%zu,%.5f,%.5f,%d,%.6f,%d\n",w,h,names[f],label(m),ref.size(),
                10*std::log10(255.*255*3*ref.size()/err),peak,step,std::sqrt(sq/(3*w*h)),dev);
        }
    }
}

void masks(){
    constexpr int w=768,h=768;
    Pipeline p(w,h);
    Boxes boxes(w,h);
    Image src(w*h),dst(w*h);
    const char *kind[]={"vertical","horizontal","diagonal","comp_mask","reverse_mask"};
    for(int k=0;k<5;k++){
        int lo[boxIndex+1],hi[boxIndex+1]={};
        std::fill_n(lo,boxIndex+1,255);
        for(int offset=0;offset<(k<3?32:1);offset++){
            for(int y=0;y<h;y++) for(int x=0;x<w;x++){
                int i=(y/2)%16, j=(x/2)%16;
                int phase=(x/32%4)*4+(y/32%4);
                int col=(__builtin_bitreverse32(unsigned(i))>>28)^phase;
                if(k==3 && (__builtin_popcount(i)&1)) col^=15;
                bool white=k>=3?j==col:((k==0?x:k==1?y:x+y)%32==offset);
                uint8_t v=white?255:0;
                src[y*w+x]=Pixel{v,v,v,255};
            }
            for(int m=3;m<=boxIndex;m++){
                if(m==boxIndex) boxes.run(src,dst);
                else p.run(src,dst,methods[m]);
                for(int y=256;y<h-256;y++) for(int x=256;x<w-256;x++){
                    int v=dst[y*w+x][0];
                    lo[m]=std::min(lo[m],v); hi[m]=std::max(hi[m],v);
                }
            }
        }
        for(int m=3;m<=boxIndex;m++)
            std::printf("%s,%s,%d,%d\n",kind[k],label(m),lo[m],hi[m]);
    }
}

void selfTest(){
    // Exhaust all integer endpoints, including falling ramps.
    Pixel buf[16];
    for(int a=0;a<=255;a++) for(int b=0;b<=255;b++){
        ramp(buf,endpoint(a),endpoint(b));
        for(int k=0;k<16;k++) for(int c=0;c<4;c++)
            assert(buf[k][c]==((31-2*k)*a+(1+2*k)*b+16)/32);
    }
    // Check tile means independently, including each guard and partial row.
    int w=192,h=151;
    Pipeline p(w,h);
    auto src=scene(w,h,0,0);
    for(auto m:{complementary,reverse4,dense}){
        p.reduce(src.data(),m);
        for(int gy=-guard;gy<p.ny-guard;gy++) for(int gx=-guard;gx<p.nx-guard;gx++){
            Color sum={};
            for(int y=0;y<32;y++) for(int x=0;x<32;x++){
                int i=y/2, j=x/2, rev=(i%2)*8+((i/2)%2)*4+((i/4)%2)*2+i/8;
                int expected=rev^((gx&3)*4+(gy&3));
                if(m==complementary && (__builtin_popcount(i)&1)) expected^=15;
                if(m==dense || j==expected)
                    sum+=load(src[clamp(gy*S+y,0,h-1)*w+clamp(gx*S+x,0,w-1)]);
            }
            sum*=m==dense?1.f/1024:1.f/64;
            for(int c=0;c<4;c++) assert(sum[c]==p.tiles[(gy+guard)*p.nx+gx+guard][c]);
        }
    }
    // Verify the mean constraint on all four cubic basis functions.
    for(int half=0;half<2;half++){
        Color mean={};
        for(int i=0;i<16;i++) mean+=p.weights[16*half+i]/16.f;
        auto fit=[](float t){
            return bspline(t)-Color{1-t,3*t-2,1-3*t,t}*float(correction);
        };
        Color diff=mean-(fit(.5f*half)+fit(.5f*(half+1)))*.5f;
        for(int c=0;c<4;c++) assert(std::abs(diff[c])<1e-6f);
    }
}

#ifndef HB_CPU_LIBRARY
int main(int argc,char **argv){
    selfTest();
    if(argc==2 && !std::strcmp(argv[1],"test")) return 0;
    if(argc==2 && !std::strcmp(argv[1],"taps")){
        for(float t:residual()) std::printf("%a\n",double(t));
        return 0;
    }
    if(argc==2 && !std::strcmp(argv[1],"masks")){
        std::puts("pattern,method,min,max"); masks(); return 0;
    }
    if(argc==2 && !std::strcmp(argv[1],"quality")){
        std::puts("width,height,scene,method,n_ref,psnr_db,peak_sampled,max_adjacent,rms_vs_comp_cubic,peak_vs_comp_cubic");
        for(int w:{1920,3840}) quality(w,w*9/16);
        return 0;
    }
    if(argc==2 && !std::strcmp(argv[1],"time")){
        std::puts("run,width,height,method,iteration,scene,ms");
        for(int run=1;run<=3;run++) for(int w:{1920,3840}) timing(w,w*9/16,run);
        return 0;
    }
    std::fprintf(stderr,"Expected test, taps, quality, masks or time\n");
    return 2;
}
#endif
