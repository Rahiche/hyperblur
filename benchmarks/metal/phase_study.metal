#include "shaders.metal"

constant ushort layoutF[16]={0,11,14,5,7,12,9,2,13,6,3,8,10,1,4,15};
constant ushort layoutA[16]={0,11,7,12,9,2,14,5,1,10,6,13,8,3,15,4};
constant ushort revA[16]={0,3,1,2,12,15,13,14,4,7,5,6,8,11,9,10};

kernel void study_reduce(texture2d<half,access::sample> src [[texture(0)]],
                         texture2d<half,access::write> dst [[texture(1)]],
                         constant BlurParams& p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    int2 tile=int2(gid)-2;
    uint g=(uint(tile.x)&3u)*4+(uint(tile.y)&3u);
    half4 sum=0;
    bool eight=p.sparseMode==8;
    for (uint t=0;t<(eight?8u:16u);t++) {
        uint i=eight?2*t+((popcount(t)^g^(g>>2))&1u):t;
        uint j=p.sparseMode==3?((reverse_bits(i)>>28)^revA[g]):layoutF[i]^layoutA[g];
        sum+=src.sample(linPixSampler,float2(tile*32)+float2(j,i)*2+1);
    }
    dst.write(sum*(eight?0.125h:0.0625h),gid);
}

kernel void study_expand(texture2d<half,access::sample> src [[texture(0)]],
                         texture2d<half,access::write> dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    reconstruct(src,dst,gid,float(dst.get_width()/src.get_width()),0);
}

kernel void study_linear(texture2d<half,access::sample> src [[texture(0)]],
                         texture2d<half,access::write> dst [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    float factor=float(src.get_width()/(dst.get_width()/32+4));
    float offset=(src.get_width()&1u)?0.5f:0.0f;
    dst.write(src.sample(linPixSampler,((float2(gid)+0.5f)/32+2)*factor+offset),gid);
}

kernel void study_input(texture2d<half,access::read> src [[texture(0)]],
                        texture2d<half,access::write> dst [[texture(1)]],
                        constant BlurParams& p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint2 xy=gid+p.frameIdx;
    uint x=xy.x, y=xy.y, kind=p.sparseMode;
    if (kind<3) {
        dst.write(src.read(xy%uint2(p.width,p.height)),gid);
        return;
    }
    bool on=false;
    if(kind==3) on=(x%32==0);
    if(kind==4) on=(y%32==0);
    if(kind==5) on=((x+y)%32==0);
    if(kind==6) on=((3*x+5*y)%37<7);
    if(kind==7) on=((x/3+y/5)%2==1);
    if(kind>=8) {
        uint g=((x>>5)&3u)*4+((y>>5)&3u);
        uint i=(y>>1)&15u, j=(x>>1)&15u;
        uint rev=reverse_bits(i)>>28;
        uint col=kind==8?rev^g^((popcount(i)&1u)?15u:0u):
                 kind==9?uint(layoutF[i]^layoutA[g]):rev^g;
        on=j==col;
    }
    half v=on?1.h:0.h;
    dst.write(half4(v,v,v,1),gid);
}

// Knots at both coarse cell edges and centers. The correction is separable
// and changes the four cubic weights without changing their support.
inline float4 knot_weights(float t,float correction) {
    float z=1-t;
    return float4(z*z*z/6,(4-6*t*t+3*t*t*t)/6,
                  (4-6*z*z+3*z*z*z)/6,t*t*t/6)
         - correction*float4(z,3*t-2,1-3*t,t);
}

kernel void study_knots(texture2d<half,access::sample> src [[texture(0)]],
                        texture2d<half,access::write> dst [[texture(1)]],
                        constant BlurParams& p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    float2 loc=float2(gid)*0.5f-0.5f;
    float2 base=floor(loc);
    float c=p.residualSigma;
    float4 x=knot_weights(loc.x-base.x,c),y=knot_weights(loc.y-base.y,c);
    float2 g=float2(x.x+x.y,y.x+y.y);
    float2 a=base-0.5f+float2(x.y,y.y)/g;
    float2 b=base+1.5f+float2(x.w,y.w)/(1-g);
    float4 aa=float4(src.sample(linPixSampler,a));
    float4 ba=float4(src.sample(linPixSampler,float2(b.x,a.y)));
    float4 ab=float4(src.sample(linPixSampler,float2(a.x,b.y)));
    float4 bb=float4(src.sample(linPixSampler,b));
    dst.write(half4(mix(mix(bb,ab,g.x),mix(ba,aa,g.x),g.y)),gid);
}
