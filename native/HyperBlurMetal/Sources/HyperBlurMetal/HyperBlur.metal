#include <metal_stdlib>
using namespace metal;

constexpr sampler edge(coord::pixel, filter::linear, address::clamp_to_edge);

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

// A single subdivision of the control grid. At odd indices use the midpoint,
// at even indices use [1,6,1]/8. The coarse grid includes one extra knot
// outside each edge so all four taps have valid data.
kernel void hb_refine(texture2d<half> src, texture2d<half,access::write> dst,
                      uint2 p [[thread_position_in_grid]]) {
    float2 q = float2(p)*.5f+1.5f;
    float2 d = select(float2(.25f),float2(0),bool2(p & 1u));
    dst.write(fan(src,q,d.x,d.y)*.25h,p);
}

// MARK: Spatially varying blur. Locations are in source pixel coordinates.
// An overlapping [1,2,2,2,2,1]/10 kernel is 3 linear taps per dimension.
inline half4 quarter(texture2d<half> src, uint2 q, bool box) {
    float2 p = float2(q)*4.f-14.f;
    if (box) return fan(src,p,1.f,1.f)*.25h;
    constexpr float d = 11.f/6.f;
    half4 axis = src.sample(edge,p+float2(d,0))+src.sample(edge,p-float2(d,0))
               + src.sample(edge,p+float2(0,d))+src.sample(edge,p-float2(0,d));
    return .09h*fan(src,p,d,d)+.12h*axis+.16h*src.sample(edge,p);
}
kernel void hb_quarter(texture2d<half> inTex, texture2d<half,access::write> dst,
                       uint2 p [[thread_position_in_grid]]) {
    if (any(p>=uint2(dst.get_width(),dst.get_height()))) return;
    dst.write(quarter(inTex,p,false),p);
}
// One 16x16 group emits 16x16 quarter samples and an 8x8 eighth field.
// One-sample halo on each side makes workgroups independent.
kernel void hb_fuse(texture2d<half> inTex, texture2d<half,access::write> q,
                     texture2d<half,access::write> a, constant uint &box,
                     uint2 group [[threadgroup_position_in_grid]],
                     uint tid [[thread_index_in_threadgroup]]) {
    threadgroup half4 tile[18*18];
    int2 last = int2(q.get_width(),q.get_height())-1;
    for(uint i=tid;i<324;i+=256){
        int2 r = int2(i%18,i/18)-1;
        int2 t = int2(group)*16+r;
        half4 v = quarter(inTex,uint2(clamp(t,int2(0),last)),box!=0);
        tile[i] = v;
        if (all(r>=0) && all(r<16) && all(t<=last)) q.write(v,uint2(t));
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if(tid>=64) return;
    uint2 b=uint2(tid%8,tid/8);
    uint2 p=group*8+b;
    if(any(p>=uint2(a.get_width(),a.get_height()))) return;
    uint base = 2*(b.y*18+b.x);
    half4 sum = 0;
    for (uint j=0;j<4;j++){
        uint k=base+j*18;
        half4 row=(tile[k]+tile[k+3])+3.h*(tile[k+1]+tile[k+2]);
        sum+= (j==1||j==2) ? 3.h*row:row;
    }
    a.write(sum*(1.h/64.h),p);
}

kernel void hb_down(texture2d<half> src, texture2d<half,access::write> dst,
                    constant float &origin, uint2 p [[thread_position_in_grid]]) {
    if(any(p>=uint2(dst.get_width(),dst.get_height()))) return;
    dst.write(fan(src,float2(p)*2.f+origin,.75f,.75f)*.25h,p);
}

struct VPass {
    float4 range; // stride, lower/upper active sigma, number of tap pairs
    float4 band;  // center, slope, maximum sigma, halo in source pixels (-1 disables)
    float4 geometry;
    float2 taps[8];
};
// Only skip if the entire support of this texel is outside this level's
// active band. Include the vertical pass radius when computing X.
kernel void hb_axis(texture2d<half> src, texture2d<half,access::write> dst,
                    constant VPass& c, uint2 p [[thread_position_in_grid]]) {
    if(any(p>=uint2(dst.get_width(),dst.get_height()))) return;
    if(c.band.w>=0){
        float2 uv=(float2(p)-1.5f)*c.range.x*c.geometry.xy;
        float d=abs(uv.y-c.band.x-c.band.y*(uv.x-.5f));
        float extent=c.band.w*(c.geometry.y+abs(c.band.y)*c.geometry.x);
        if (d+extent<c.range.y || d-extent>c.range.z) return;
    }
    float2 base=float2(p)+.5f;
    half4 sum=0;
    for(uint i=0;i<uint(c.range.w);i++){
        float2 offset=c.geometry.zw*c.taps[i].x;
        sum += (src.sample(edge,base+offset)+src.sample(edge,base-offset))*half(c.taps[i].y);
    }
    dst.write(sum,p);
}

struct VParams {
    float4 setup; // center, slope, max strength, type
    float4 size;  // width, height, level count, unused
    float4 level[12]; // sigma squared, inverse stride, shift, inverse delta
};
struct VPos {float4 pos [[position]]; float2 uv;};
vertex VPos hb_vertex(uint index [[vertex_id]]){
    float2 uv=float2((index<<1)&2,index&2);
    return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
}
constexpr sampler normalizedEdge(coord::normalized,filter::linear,address::clamp_to_edge);
fragment half4 hb_variable(VPos v [[stage_in]], array<texture2d<half>,12> fields [[texture(0)]],
                           texture2d<half> mask [[texture(12)]],constant VParams& s [[buffer(0)]]){
    float2 p=v.uv*s.size.xy;
    float a = s.setup.w==0 ? smoothstep(.062f,.44f,abs(v.uv.y-s.setup.x-s.setup.y*(v.uv.x-.5f)))
                          : saturate(float(mask.sample(normalizedEdge,v.uv).r));
    if(a<=0) return fields[0].sample(edge,p);
    uint last=uint(s.size.z)-1;
    float4 top=s.level[last];
    if(a>=1 && s.setup.z*s.setup.z==top.x) return fields[last].sample(edge,p*top.y+top.z);
    float sigma = a*s.setup.z;
    float variance = sigma*sigma;
    uint k=1;
    while(k<last && variance>s.level[k].x) ++k;
    float4 lo=s.level[k-1],hi=s.level[k];
    half blend=half(saturate((variance-lo.x)*hi.w));
    return mix(fields[k-1].sample(edge,p*lo.y+lo.z),fields[k].sample(edge,p*hi.y+hi.z),blend);
}
