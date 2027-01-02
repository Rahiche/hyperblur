// Experimental adapter. The included prototype and original test bridge are unchanged.
#include "bench.cpp"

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
            uint16x8_t a={},b={};
            for (int j=0;j<B;j++) {
                auto r=reinterpret_cast<const uint8_t*>(src+(y+j)*w+x);
                for (int k=0;k<4*B;k+=16) {
                    auto v=vld1q_u8(r+k);
                    a=vaddw_u8(a,vget_low_u8(v)); b=vaddw_high_u8(b,v);
                }
            }
            mean=collapse(a+b,1.f/(B*B));
        } else {
            // Covers both guard tiles and the partial last row. Clamp before summing.
            for (int j=0;j<B;j++) for (int i=0;i<B;i++)
                mean+=load(src[clamp(y+j,0,h-1)*w+clamp(x+i,0,w-1)]);
            mean*=1.f/(B*B);
        }
        p.tiles[gy*p.nx+gx]=mean;
    }
}

// Same 4-channel fixed-point arithmetic as ramp(). Discard alpha in registers,
// packing 16 BGR pixels (48 bytes) per segment directly into the encoder input.
static inline void writeBGR(uint8_t* d,uint16x4_t a,uint16x4_t b){
    uint16x4_t delta=b-a, first=vshl_n_u16(a,5)+delta+128;
    uint16x8_t p=vcombine_u16(first,first+delta*2), step=vcombine_u16(delta,delta)*4;
    uint8x16_t q[4];
    for(int i=0;i<4;i++){
        auto v=p+step;
        q[i]=vshrn_high_n_u16(vshrn_n_u16(p,8),v,8);
        p=v+step;
    }
    const uint8x16_t skipA={0,1,2,4,5,6,8,9,10,12,13,14,16,17,18,20};
    const uint8x16_t skipB={5,6,8,9,10,12,13,14,16,17,18,20,21,22,24,25};
    const uint8x16_t skipC={10,12,13,14,16,17,18,20,21,22,24,25,26,28,29,30};
    vst1q_u8(d,   vqtbl2q_u8({q[0],q[1]},skipA));
    vst1q_u8(d+16,vqtbl2q_u8({q[1],q[2]},skipB));
    vst1q_u8(d+32,vqtbl2q_u8({q[2],q[3]},skipC));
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
