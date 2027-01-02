// Experimental adapter. The included prototype and original test bridge are unchanged.
#include "bridge_linux.cpp"

// For a D:1 scaled JPEG, each decoded pixel occupies D x D physical pixels.
// A dense 32x32 target tile therefore contains (32/D)^2 decoded pixels.
template<int D>
static void reduce_decoded(Pipeline& p, const Pixel* src) {
    constexpr int B = S / D;
    static_assert(D == 2 || D == 4 || D == 8);
    assert(p.w%D==0 && p.h%D==0);
    const int w=p.w/D, h=p.h/D;
    for (int gy=0;gy<p.ny;gy++) for (int gx=0;gx<p.nx;gx++) {
        int x=(gx-guard)*B,y=(gy-guard)*B;
        Color mean={};
        if (x>=0 && y>=0 && x+B<=w && y+B<=h) {
            auto a=_mm_setzero_si128(),b=a,z=a;
            for (int j=0;j<B;j++) {
                auto r=reinterpret_cast<const __m128i*>(src+(y+j)*w+x);
                for (int k=0;k<B/4;k++) {
                    auto v=_mm_loadu_si128(r+k);
                    a=_mm_add_epi16(a,_mm_unpacklo_epi8(v,z));
                    b=_mm_add_epi16(b,_mm_unpackhi_epi8(v,z));
                }
            }
            mean=collapse(_mm_add_epi16(a,b),1.f/(B*B));
        } else {
            // Covers both guard tiles and the partial last row. Clamp before summing.
            for (int j=0;j<B;j++) for (int i=0;i<B;i++)
                mean+=load(src[clamp(y+j,0,h-1)*w+clamp(x+i,0,w-1)]);
            mean*=1.f/(B*B);
        }
        p.tiles[gy*p.nx+gx]=mean;
    }
}

// Preserve original SSE ramp arithmetic. Compress four 16-byte BGRA
// registers to three BGR registers with SSSE3 byte shuffles.
static inline void writeBGR(uint8_t* d,__m128i a,__m128i b) {
    alignas(16) Pixel temp[16];
    ramp(temp,a,b);
    auto select=_mm_setr_epi8(0,1,2,4,5,6,8,9,10,12,13,14,-1,-1,-1,-1);
    __m128i c[4];
    for (int j=0;j<4;j++)
        c[j]=_mm_shuffle_epi8(_mm_load_si128(reinterpret_cast<const __m128i*>(temp)+j),select);
    auto dst=reinterpret_cast<__m128i*>(d);
    _mm_storeu_si128(dst,_mm_or_si128(c[0],_mm_slli_si128(c[1],12)));
    _mm_storeu_si128(dst+1,_mm_or_si128(_mm_srli_si128(c[1],4),_mm_slli_si128(c[2],8)));
    _mm_storeu_si128(dst+2,_mm_or_si128(_mm_srli_si128(c[2],8),_mm_slli_si128(c[3],4)));
}

static void drawBGR(Pipeline& p,uint8_t* dst) {
    // Same vertical spline, knot positions and correction as Pipeline::draw<fit16>.
    constexpr float c=correction;
    for(int y=0;y<p.h;y++,dst+=3*p.w){
        int t=y+16,nx=p.nx;
        auto r=p.filtered.data()+(t/S)*nx; auto v=p.vertical.data();
        Color wy=p.weights[t%S];
        for(int i=0;i<nx;i++)
            v[i]=r[i]*wy[0]+r[i+nx]*wy[1]+r[i+2*nx]*wy[2]+r[i+3*nx]*wy[3];
        auto start=knot((v[0]+v[3])*(1.f/48-c/2)+(v[1]+v[2])*(23.f/48+c/2));
        for(int x=0;x<p.w;x+=S,v++){
            auto mid=knot((v[1]+v[3])*(1.f/6-c)+v[2]*(2.f/3+2*c));
            auto end=knot((v[1]+v[4])*(1.f/48-c/2)+(v[2]+v[3])*(23.f/48+c/2));
            writeBGR(dst+3*x,start,mid);writeBGR(dst+3*x+48,mid,end);start=end;
        }
    }
}

extern "C" void scaledHB(Bench* q,const Pixel* src,void* dst,int divisor,int bgr) {
    auto &p=q->p;
    switch(divisor) {
      case 1: p.reduce(src,dense); break;
      case 2: reduce_decoded<2>(p,src); break;
      case 4: reduce_decoded<4>(p,src); break;
      case 8: reduce_decoded<8>(p,src); break;
      default: std::abort();
    }
    p.filter();
    if(bgr) drawBGR(p,reinterpret_cast<uint8_t*>(dst));
    else p.draw<fit16>(reinterpret_cast<Pixel*>(dst));
}
