#include <metal_stdlib>
using namespace metal;

constexpr sampler edge(coord::pixel, filter::linear, address::clamp_to_edge);

// Exactly tile the source with adjacent 2x2 footprints. The extra ring is
// sampled *outside* the image, repeating original pixels, not cell averages.
template<int N>
inline half4 area(texture2d<half> src, uint2 gid) {
    float2 p = (float2(gid)-2.f)*N + 1.f;
    half4 sum = 0;
    #pragma unroll
    for (int y=0; y<N; y+=2) {
        #pragma unroll
        for (int x=0; x<N; x+=2) sum += src.sample(edge, p+float2(x,y));
    }
    return sum*half(4.f/(N*N));
}

kernel void hb_area8(texture2d<half> src, texture2d<half,access::write> dst,
                     uint2 p [[thread_position_in_grid]]) {
    dst.write(area<8>(src,p),p);
}

struct Params { float stride; float pairs; float origin; float unused; float2 taps[18]; };

// Filter and decimate at once. Each tap combines two adjacent texels with
// hardware interpolation. Grid knots sit on cell boundaries, starting at 0.
template<bool X>
inline half4 smooth(texture2d<half> src, uint2 p, constant Params &c) {
    float2 pos = X ? float2(float(p.x)*c.stride+c.origin, p.y+.5f)
                   : float2(p.x+.5f, float(p.y)*c.stride+c.origin);
    float4 v = 0;
    for (uint i=0; i<uint(c.pairs); i++) {
        float2 d = X ? float2(c.taps[i].x,0) : float2(0,c.taps[i].x);
        v += float4(src.sample(edge,pos+d)+src.sample(edge,pos-d))*c.taps[i].y;
    }
    return half4(v);
}

kernel void hb_x(texture2d<half> src, texture2d<half,access::write> dst,
                 constant Params &c, uint2 p [[thread_position_in_grid]]) {
    dst.write(smooth<true>(src,p,c),p);
}
kernel void hb_y(texture2d<half> src, texture2d<half,access::write> dst,
                 constant Params &c, uint2 p [[thread_position_in_grid]]) {
    dst.write(smooth<false>(src,p,c),p);
}

kernel void hb_expand(texture2d<half> src, texture2d<half,access::write> dst,
                      constant float &inv, uint2 p [[thread_position_in_grid]]) {
    dst.write(src.sample(edge,(float2(p)+.5f)*inv+.5f),p);
}
// Quarter-resolution samples to 8px lattice with separable [1,3,3,1]/8.
// Adjacent lobes overlap so fine detail moves gradually between cells.
kernel void hb_overlap(texture2d<half> src, texture2d<half,access::write> dst,
                       uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*2.f+1.f;
    float2 d(.75f,.75f), e(.75f,-.75f);
    dst.write((src.sample(edge,q+d) + src.sample(edge,q-d) +
               src.sample(edge,q+e) + src.sample(edge,q-e))*.25h,p);
}

inline half4 fan(texture2d<half> src,float2 p,float dx,float dy) {
    float2 d(dx,dy),e(dx,-dy);
    return (src.sample(edge,p+d)+src.sample(edge,p-d))+(src.sample(edge,p+e)+src.sample(edge,p-e));
}
// [1,3,5,7,7,5,3,1] / 32 on each axis. Every input contributes.
// Evaluate pairs (7,5) and (3,1) on both sides via linear sampling.
kernel void hb_tent4(texture2d<half> src, texture2d<half,access::write> dst,
                     uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*4.f-14.f;
    float a = 11.f/12.f, b = 2.75f;
    half4 sum = 9.h*fan(src,q,a,a) + 3.h*(fan(src,q,b,a)+fan(src,q,a,b)) + fan(src,q,b,b);
    dst.write(sum*(1.h/64.h),p);
}
kernel void hb_short4(texture2d<half> src, texture2d<half,access::write> dst,
                      uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*4.f-14.f;
    float d = 11.f/6.f;
    half4 sum = 4.h*src.sample(edge,q)+fan(src,q,d,d);
    sum += 2.h*(src.sample(edge,q+float2(d,0)) + src.sample(edge,q-float2(d,0)) +
                src.sample(edge,q+float2(0,d)) + src.sample(edge,q-float2(0,d)));
    dst.write(sum*(1.h/16.h),p);
}

// 16-wide tent integrated over pixel footprints, sampled every 8 pixels.
// Pair weights (15,13), (11,9), (7,5), (3,1). Two extra cells per edge.
kernel void hb_tent8(texture2d<half> src, texture2d<half,access::write> dst,
                     uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*8.f-12.f;
    const float a[4] = {.5f+13.f/28.f,2.5f+9.f/20.f,4.5f+5.f/12.f,6.75f};
    const half w[4] = {7.h,5.h,3.h,1.h};
    half4 sum = 0;
    #pragma unroll
    for (int j=0;j<4;j++) {
        half4 row = 0;
        #pragma unroll
        for (int i=0;i<4;i++) row += w[i]*fan(src,q,a[i],a[j]);
        sum += w[j]*row;
    }
    dst.write(sum*(1.h/1024.h),p);
}

// A single subdivision of the control grid. At odd indices use the midpoint,
// at even indices use [1,6,1]/8. The coarse grid includes one extra knot
// outside each edge so all four taps have valid data.
kernel void hb_refine(texture2d<half> src, texture2d<half,access::write> dst,
                      uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*.5f+1.5f;
    float2 d = select(float2(.25f),float2(0),bool2(p & 1u));
    dst.write(fan(src,q,d.x,d.y)*.25h,p);
}
