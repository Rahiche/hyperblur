#include <metal_stdlib>
using namespace metal;

constexpr sampler photo(coord::normalized, filter::linear, address::clamp_to_edge);
constexpr sampler pixel(coord::pixel, filter::linear, address::clamp_to_edge);

// Two independently moving photographs and a diagonal reveal, like a timeline
// transition. The focus effect applies after the animation and its cut line.
kernel void timeline(texture2d<half> a, texture2d<half> b, texture2d<half, access::write> out,
                     constant float4 &pose, uint2 p [[thread_position_in_grid]]) {
    float2 uv = (float2(p)+.5f)/float2(out.get_width(),out.get_height());
    if (pose.w > .5f) { out.write(half4(half3(uv.x>=.5f ? 1.h:0.h),1.h),p); return; }
    float2 va = (uv-.5f)*(.87f+.06f*pose.x)+.5f+float2(.03f*pose.y, .02f*pose.x);
    float2 vb = (uv-.5f)*(.85f-.08f*pose.x)+.5f-float2(.03f*pose.y, .02f*pose.x);
    float cut = uv.x+.14f*(uv.y-.5f)-(.5f+.74f*pose.z);
    half w = half(smoothstep(-.01f,.01f,cut));
    out.write(mix(a.sample(photo,va),b.sample(photo,vb),w),p);
}

struct Settings {
    float center, tilt, maxSigma, count;
    float4 level[12]; // sigma, scale, border, reserved
};

inline float amount(float2 uv, constant Settings& params) {
    float d = abs(uv.y - params.center - params.tilt*(uv.x-.5f));
    return smoothstep(.062f, .44f, d);
}

kernel void maskImage(texture2d<half,access::write> dest,
                      constant Settings& s, uint2 p [[thread_position_in_grid]]) {
    float2 uv = (float2(p)+.5f)/float2(dest.get_width(),dest.get_height());
    dest.write(half4(half3(amount(uv,s)),1.h),p);
}

// Reconstruct only the two samples needed per pixel at that location.
// The same variance interpolation, focus function and output for all stacks.
kernel void focus(array<texture2d<half>,12> fields [[texture(0)]],
                  texture2d<half,access::write> dest [[texture(12)]],
                  constant Settings& s, uint2 p [[thread_position_in_grid]]) {
    float2 pos = float2(p)+.5f;
    float2 uv = pos/float2(dest.get_width(),dest.get_height());
    float sigma = s.maxSigma*amount(uv,s);
    uint k = 1;
    while (k+1<uint(s.count) && sigma>s.level[k].x) ++k;
    float4 a = s.level[k-1], b = s.level[k];
    half blend = half(saturate((sigma*sigma-a.x*a.x)/(b.x*b.x-a.x*a.x)));
    half4 lo = fields[k-1].sample(pixel,pos*a.y+a.z);
    half4 hi = fields[k].sample(pixel,pos*b.y+b.z);
    dest.write(mix(lo,hi,blend),p);
}

struct Vertex { float4 position [[position]]; float2 uv; };
vertex Vertex showVertex(uint id [[vertex_id]]) {
    float2 uv = float2((id<<1)&2,id&2);
    return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
}
fragment half4 showFragment(Vertex v [[stage_in]], texture2d<half> image [[texture(0)]]) {
    return image.sample(photo,v.uv);
}
