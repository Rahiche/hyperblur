#include <metal_stdlib>
using namespace metal;
constexpr sampler pix(coord::pixel, address::clamp_to_edge, filter::linear);
constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);

// The bundled AVC reel is video-range BT.709. The same centred chroma
// reconstruction and transfer function are used in every rendering path.
inline float3 rgb(float y, float2 uv) {
    float2 d = (uv * 255.f - 128.f) / 224.f;
    return (y * 255.f - 16.f) / 219.f +
        float3(1.5748f*d.y, -.187324f*d.x-.468124f*d.y, 1.8556f*d.x);
}
inline float3 decode(texture2d<float> y, texture2d<float> uv, float2 p) {
    p = clamp(p, .5f, float2(y.get_width(), y.get_height()) - .5f);
    return saturate(rgb(y.sample(pix, p).r, uv.sample(pix, p*.5f).rg));
}
kernel void convertFrame(texture2d<float> y, texture2d<float> uv,
                         texture2d<float, access::write> copy, uint2 p [[thread_position_in_grid]]) {
    copy.write(float4(decode(y, uv, float2(p)+.5f), 1), p);
}

constant ushort rows[16]={6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0};
constant ushort phase[16]={0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7};
// One SIMD group per cell. Fold the affine colour transform into the
// reduction, after averaging luma and chroma on their native grids.
// Video height is not a multiple of 32. Clamp each plane at its own edge.
kernel void means(texture2d<float> y, texture2d<float> uv, texture2d<float> copy,
                  texture2d<float, access::write> grid, constant uint& mode [[buffer(0)]],
                  uint2 group [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    int2 tile = int2(group) - 2;
    float2 o = float2(tile*32);
    float3 result = 0;
    if (mode == 1) {
        for (uint k=lane;k<256;k+=32)
            result += copy.sample(pix, o+float2(k%16,k/16)*2+1).rgb;
        result = simd_sum(result) / 256.f;
    } else if (mode == 6) {
        // Fused dense control. Convert one bilinear sample of both planes
        // per 2 x 2 footprint without staging a full RGB frame.
        for (uint k=lane;k<256;k+=32)
            result += decode(y,uv,o+float2(k%16,k/16)*2+1);
        result = simd_sum(result) / 256.f;
    } else if (mode == 7) {
        // Uniform lattice control with one shared 2 x 2 sample per 8 x 8 region.
        if(lane<16) result=decode(y,uv,o+float2(lane%4,lane/4)*8+4);
        result=simd_sum(result)/16.f;
    } else {
        float l = 0;
        float2 c = 0;
        if (mode == 2 || mode == 4) {
            for (uint k=lane;k<256;k+=32)
                l += y.sample(pix, o+float2(k%16,k/16)*2+1).r;
            l = simd_sum(l) / 256.f;
        } else {
            uint i=lane&15u, s=phase[4*(uint(tile.x)&3u)+(uint(tile.y)&3u)];
            uint j=rows[i]^s^((lane>>4)*15u);
            l = simd_sum(y.sample(pix, o+float2(j,i)*2+1).r) / 32.f;
        }
        if (mode == 2 || mode == 3) {
            for (uint k=lane;k<64;k+=32)
                c += uv.sample(pix, o*.5f+float2(k%8,k/8)*2+1).rg;
            c = simd_sum(c) / 64.f;
        } else {
            if (lane<16) c=uv.sample(pix, o*.5f+float2(lane%4,lane/4)*4+2).rg;
            c = simd_sum(c) / 16.f;
        }
        result = saturate(rgb(l,c));
    }
    if (!lane) grid.write(float4(result,1),group);
}
struct Bank {
    float2 taps[12][12];
    float slice[256];
};
kernel void horizontal(texture2d<half> input [[texture(0)]],
                       texture3d<half,access::write> output [[texture(1)]],
                       constant Bank& b [[buffer(0)]],uint3 p [[thread_position_in_grid]]) {
    float2 pos=(float2(p.xy)+.5f)/float2(input.get_width(),input.get_height());
    float4 sum=0;
    #pragma unroll
    for(int i=0;i<12;i++){
        float2 t=b.taps[p.z][i];
        sum+=float4(input.sample(lin,pos+float2(t.x/input.get_width(),0)))*t.y;
    }
    output.write(half4(sum),p);
}

kernel void vertical(texture3d<half> input [[texture(0)]],
                     texture3d<half,access::write> output [[texture(1)]],
                     constant Bank& b [[buffer(0)]],uint3 p [[thread_position_in_grid]]) {
    float3 pos=(float3(p)+.5f)/float3(input.get_width(),input.get_height(),input.get_depth());
    float4 sum=0;
    #pragma unroll
    for(int i=0;i<12;i++){
        float2 t=b.taps[p.z][i];
        sum+=float4(input.sample(lin,pos+float3(0,t.x/input.get_height(),0)))*t.y;
    }
    output.write(half4(sum),p);
}

// Same 10 x 5 array of liquid pairs as the Android reel. The clear control
// retains the animated rims and background conversion.
kernel void compose(texture2d<float> y, texture2d<float> uv, texture2d<float,access::read> copy,
                    texture3d<half> atlas, texture2d<float,access::write> out,
                    constant uint& mode [[buffer(0)]], constant float& time [[buffer(1)]],
                    uint2 p [[thread_position_in_grid]]) {
    float2 point=float2(p)+.5f;
    float3 bg=mode==1 ? copy.read(p).rgb : decode(y,uv,point);
    float2 u=point/float2(y.get_width(),y.get_height());
    float2 cell=float2(u.x,1-u.y)*float2(10,5);
    float2 id=floor(cell);
    float ph=time*M_PI_F+dot(id,float2(.79f,2.15f));
    float2 local=cell-id-.5f-.075f*float2(cos(ph),sin(ph));
    float a=.17f+.055f*cos(.5f*ph), b=.174f;
    float f=dot(local,local)+a*a-sqrt(4*a*a*local.x*local.x+b*b*b*b);
    if (f<.005f && all(abs(local)<float2(.32f,.20f))) {
        if (mode) {
            float z=1.999f*(1+cos(.5f*ph));
            float2 q=(point/32+2)/float2(atlas.get_width(),atlas.get_height());
            float3 blur=float3(atlas.sample(lin,float3(q,(z+.5f)*.2f)).rgb);
            bg=mix(blur,bg,smoothstep(-.002f,.002f,f));
        }
        bg=mix(bg,float3(.85f,.96f,1),.8f*(1-smoothstep(.001f,.005f,abs(f))));
    }
    out.write(float4(bg,1),p);
}

// At only 16 sites a group reduction can cost more than the reads.
// Give one thread the whole cell. Use identical plane conversion for the
// regular control and the stratified sampler.
kernel void compact(texture2d<float> y, texture2d<float> uv,
                    texture2d<float,access::write> grid,
                    constant uint& mode [[buffer(0)]],
                    uint2 group [[thread_position_in_grid]]) {
    int2 tile=int2(group)-2;
    float2 origin=float2(tile*32);
    uint s=phase[4*(uint(tile.x)&3u)+(uint(tile.y)&3u)];
    float3 sum=0;
    #pragma unroll
    for (uint i=0;i<16;i++) {
        uint j=rows[i]^s;
        float2 p=mode==8 ? float2(i%4,i/4)*8+4 : float2(j,i)*2+1;
        sum+=decode(y,uv,origin+p);
        if(mode==10) sum+=decode(y,uv,origin+float2(j^15u,i)*2+1);
    }
    grid.write(float4(sum/(mode==10 ? 32.f : 16.f),1),group);
}
