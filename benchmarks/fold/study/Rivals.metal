// Independent Metal implementations of the isotropic operators described in
// study/README.md. All are computed in the same encoder model as Fold.
#include <metal_stdlib>
using namespace metal;
constexpr sampler clampLinear(coord::pixel, filter::linear, address::clamp_to_edge);
#define PAIR texture2d<half> s, texture2d<half,access::write> d
#define AT uint2 i [[thread_position_in_grid]]

// Smol Gaussian. Each level has a one-texel copy of the original outer edge.
// At the border both fetches collapse onto that edge.
kernel void boxFour(PAIR,constant float4& p,AT) {
    float2 q=4.f*float2(i)+p.zw-2.f;
    // With an existing border the upper sample at index 0 hits position 0.
    float2 a(1,1),b(1,-1);
    d.write(((s.sample(clampLinear,q-a)+s.sample(clampLinear,q+a))
            +(s.sample(clampLinear,q-b)+s.sample(clampLinear,q+b)))*.25h,i);
}
kernel void boxHalf(PAIR,constant float4& p,AT) {
    d.write(s.sample(clampLinear,2.f*float2(i)+p.zw-1.f),i);
}
inline float3 span(float k,float n,float pad,float outSize) {
    if(k<0) return float3(.5f,.5f,0);
    if(k>=outSize) return float3(n+2*pad-.5f,n+2*pad-.5f,0);
    float len=n/outSize, x=k*len+pad, u=floor(x), r=x-u;
    float first=min(len,2-r);
    return float3(u+.5f+saturate(1-(1-r)/first),u+2.5f,saturate(1-first/len));
}
kernel void boxOdd(PAIR,constant float4& p,AT) {
    float3 a=span(float(i.x)-1,p.x,p.z,d.get_width()-2);
    float3 b=span(float(i.y)-1,p.y,p.w,d.get_height()-2);
    float4 v=float4(s.sample(clampLinear,float2(a.x,b.x)));
    bool twoX=p.x!=2*(d.get_width()-2) && p.x!=d.get_width()-2;
    if(twoX) v=mix(v,float4(s.sample(clampLinear,float2(a.y,b.x))),a.z);
    if(p.y!=2*(d.get_height()-2) && p.y!=d.get_height()-2){
        float4 w=float4(s.sample(clampLinear,float2(a.x,b.y)));
        if(twoX) w=mix(w,float4(s.sample(clampLinear,float2(a.y,b.y))),a.z);
        v=mix(v,w,b.z);
    }
    d.write(half4(v),i);
}
kernel void smolPass(PAIR,constant float4* p,AT) {
    float2 q=float2(i)+.5f;
    float4 v=float4(s.sample(clampLinear,q))*p[0].z;
    for(uint j=1;j<=uint(p[0].w);++j) {
        float2 delta=p[0].xy*p[j].x;
        v+=(float4(s.sample(clampLinear,q+delta))+float4(s.sample(clampLinear,q-delta)))*p[j].y;
    }
    d.write(half4(v),i);
}
// All study axes magnify by more than two. Group adjacent spline basis
// functions into the two hardware linear lookups for that axis.
inline float3 spline(float x) {
    float t=fract(x), r=1-t;
    float first=r*r*r/6, last=t*t*t/6;
    float right=(1+t*(3+t*(3-2*t)))/6;
    return float3(floor(x)+1.5f-first/(1-right),floor(x)+2.5f+last/right,right);
}
kernel void smolExpand(PAIR,constant float2& inv,AT) {
    float2 x=(float2(i)+.5f)*inv-.5f;
    float3 a=spline(x.x),b=spline(x.y);
    float4 top=mix(float4(s.sample(clampLinear,float2(a.x,b.x))),
                   float4(s.sample(clampLinear,float2(a.y,b.x))),a.z);
    float4 bottom=mix(float4(s.sample(clampLinear,float2(a.x,b.y))),
                      float4(s.sample(clampLinear,float2(a.y,b.y))),a.z);
    d.write(half4(mix(top,bottom,b.z)),i);
}

// Dual Kawase. Down offsets are half a destination texel. Up offsets
// are in source texels. Fuse the fractional mix into the first up pass.
inline float4 diagonals(texture2d<half> s,float2 q,float2 a){
    float2 b=float2(a.x,-a.y);
    return float4(s.sample(clampLinear,q-a))+float4(s.sample(clampLinear,q+a))
         +float4(s.sample(clampLinear,q-b))+float4(s.sample(clampLinear,q+b));
}
kernel void dkDown(PAIR,constant float4& p,AT) {
    float2 q=(float2(i)+.5f)*p.xy;
    d.write(half4(.5f*float4(s.sample(clampLinear,q))+.125f*diagonals(s,q,p.xy*.5f)),i);
}
kernel void dkUp(PAIR,texture2d<half,access::read> base,constant float4& p,AT) {
    float2 q=(float2(i)+.5f)*p.xy;
    float2 x(1,0),y(0,1);
    float4 v=float4(s.sample(clampLinear,q+x))+float4(s.sample(clampLinear,q-x))
            +float4(s.sample(clampLinear,q+y))+float4(s.sample(clampLinear,q-y));
    v=(v+2*diagonals(s,q,.5f))/12.f;
    if(p.z<1) v=mix(float4(base.read(i)),v,p.z);
    d.write(half4(v),i);
}
#undef PAIR
#undef AT

// Binomial restriction from fine index 8 to coarse index 4 at the origin.
// [1,4,6,4,1]/16 = .375 * center + .3125 * samples at +/- 1.2.
kernel void halve(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    float2 p=2.f*float2(i)+.5f;
    float2 a(1.2f,0),b(0,1.2f);
    float4 axes=float4(s.sample(clampLinear,p+a))+float4(s.sample(clampLinear,p-a))
               +float4(s.sample(clampLinear,p+b))+float4(s.sample(clampLinear,p-b));
    float4 v=36*float4(s.sample(clampLinear,p))+30*axes+25*diagonals(s,p,1.2f);
    d.write(half4(v/256.f),i);
}
struct BridgePacket { int count,low; float refine,inv; float2 taps[64]; };
template<bool X> inline half4 bridgeAxis(texture2d<half> s,uint2 i,constant BridgePacket& p){
    int k=int(X ? i.x:i.y)-1;
    float2 q=float2(i)+.5f;
    q[X?0:1]=float(k+(p.low?4:8))+.5f;
    int start=p.low ? 0:32*(k&1);
    float4 v=0;
    for(int j=0;j<p.count;++j){
        float2 t=p.taps[start+j];
        v+=t.y*float4(s.sample(clampLinear,q+(X?float2(t.x,0):float2(0,t.x))));
    }
    return half4(v);
}
kernel void bridgeX(texture2d<half> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    d.write(bridgeAxis<true>(s,i,p),i);
}
kernel void bridgeY(texture2d<half> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    d.write(bridgeAxis<false>(s,i,p),i);
}
kernel void lift(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    // grid carries one guard knot on both sides, unlike subdivide.
    float2 q=float2(i)*.5f+1.f;
    float2 a=select(float2(0),float2(.25f),bool2(i&1u));
    d.write(four(s,q,a.x,a.y)*.25h,i);
}

// For the diagnostic half-float path only. Three edges with different phase
// offsets or a high-intensity isolated point, well below half saturation.
kernel void stimulus(texture2d<half> unused,texture2d<half,access::write> d,constant float4& p,uint2 i [[thread_position_in_grid]]){
    float3 rgb=saturate(float(i.x)+1.f-p.xyz);
    if(p.w>0) rgb=float3(all(i==uint2(p.xy)) ? p.w:0.f);
    d.write(half4(half3(rgb),1.h),i);
}

// Dyadic decomposition of the tent: [1], [3,5], [7,7], [5,3], [1].
// Every within-pair ratio, phase and coefficient is representable exactly.
kernel void tentExact(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]){
    float2 p=float2(i)*4-14;
    constexpr float dx[]={-3.5f,-1.875f,0,1.875f,3.5f};
    constexpr float w[]={1,8,14,8,1};
    float4 sum=0;
    for(int y=0;y<5;y++)
        for(int x=0;x<5;x++)
            sum+=float4(s.sample(clampLinear,p+float2(dx[x],dx[y])))*(w[x]*w[y]);
    d.write(half4(sum/1024.f),i);
}
kernel void halveExact(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]){
    float2 p=2.f*float2(i)+.5f;
    float4 sum=diagonals(s,p,.25f)+diagonals(s,p,1.25f);
    float2 a(.25f,1.25f),b(1.25f,.25f);
    sum+=diagonals(s,p,a)+diagonals(s,p,b);
    d.write(half4(sum/16.f),i);
}

// Preserve the sum over deposit phases even when the sampler uses
// 8 fractional bits. With 3:1 pair weights, outer fraction = 3*inner - 1.
kernel void tentBalanced(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]){
    float2 p=float2(i)*4-14;
    constexpr float a=.5f+107.f/256, b=2.5f+65.f/256;
    d.write((9.h*four(s,p,a,a)+3.h*(four(s,p,a,b)+four(s,p,b,a))+four(s,p,b,b))*(1.h/64.h),i);
}

// Full input resolution, sparse *evaluation*, dense Gaussian support. Grid
// samples use all rows and 128 columns with a different offset per photo.
inline uint column(uint i,uint n,float offset) {
    return uint((i+offset)*float(n)/128.f);
}
kernel void checkColumns(texture2d<float,access::read> s, texture2d<float,access::write> d,
                         constant float4& p, uint2 i [[thread_position_in_grid]]) {
    int x=int(column(i.x,s.get_width(),p.y));
    int r=int(ceil(5*p.x));
    float4 v=0;
    float norm=0;
    for(int k=-r;k<=r;k++){
        float f=float(k)/p.x;
        float t=exp(-.5f*f*f);
        v+=t*s.read(uint2(clamp(x+k,0,int(s.get_width())-1),i.y));
        norm+=t;
    }
    d.write(v/norm,i);
}
// Use the very same pixel selection as the reference.
kernel void gatherImage(texture2d<float,access::read> s, texture2d<float,access::write> d,
                        constant float4& p, uint2 i [[thread_position_in_grid]]) {
    uint x=column(i.x,s.get_width(),p.y);
    d.write(s.read(uint2(x,i.y)),i);
}
