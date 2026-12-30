// The two decoder planes stay in the CVPixelBuffer. No RGB image is needed
// before reduction. Only the comparison mode dispatches stageRGB.
static const char *HBMetal = R"METAL(
#include <metal_stdlib>
using namespace metal;
constexpr sampler px(coord::pixel, address::clamp_to_edge, filter::linear);
constexpr sampler uv(coord::normalized, address::clamp_to_edge, filter::linear);

struct Config {
    float2 weights[19];
    float2 edge;
    float4 rect;
    float radius;
    uint fromCopy;
    uint fullRange;
    uint use601;
};
inline float3 rgb(float y, float2 c, constant Config& b) {
    y = b.fullRange ? y : (255.f*y-16.f)/219.f;
    c = (255.f*c-128.f)/(b.fullRange ? 255.f : 224.f);
    return saturate(y+(b.use601 ?
        float3(1.402f*c.y,-.344136f*c.x-.714136f*c.y,1.772f*c.x) :
        float3(1.5748f*c.y,-.187324f*c.x-.468124f*c.y,1.8556f*c.x)));
}
inline float3 decode(texture2d<float> y,texture2d<float> c,float2 p,constant Config& b) {
    return rgb(y.sample(px,p).r,c.sample(px,p*.5f).rg,b);
}
kernel void stageRGB(texture2d<float> y,texture2d<float> c,texture2d<float,access::write> dest,
                     constant Config& b [[buffer(0)]],uint2 t [[thread_position_in_grid]]) {
    dest.write(float4(decode(y,c,float2(t)+.5f,b),1),t);
}
kernel void reduce8(texture2d<float> y,texture2d<float> c,texture2d<float> copy,
                    texture2d<float,access::write> dest,
                    constant Config& b [[buffer(0)]],uint2 t [[thread_position_in_grid]]) {
    float2 base=float2(t*8);
    float3 result=0;
    if(b.fromCopy) {
        for(uint i=0;i<16;i++) result+=copy.sample(px,base+float2(i%4,i/4)*2+1).rgb;
        result*=.0625f;
    } else {
        float l=0; float2 chroma=0;
        for(uint i=0;i<16;i++) l+=y.sample(px,base+float2(i%4,i/4)*2+1).r;
        for(uint i=0;i<4;i++) chroma+=c.sample(px,base*.5f+float2(i%2,i/2)*2+1).rg;
        result=rgb(l*.0625f,chroma*.25f,b);
    }
    dest.write(float4(result,1),t);
}
kernel void filterGrid(texture2d<float> src,texture2d<float,access::write> dst,
                       constant Config& b [[buffer(0)]],constant float2& axis [[buffer(1)]],
                       uint2 t [[thread_position_in_grid]]) {
    float2 p=float2(t)+.5f;
    float4 sum=src.sample(px,p)*b.weights[0].y;
    for(int k=1;k<19;k++){
        if(b.weights[k].y==0.f) break;
        float2 d=b.weights[k].x*axis;
        sum+=(src.sample(px,p+d)+src.sample(px,p-d))*b.weights[k].y;
    }
    dst.write(sum,t);
}
kernel void finishFrame(texture2d<float> y,texture2d<float> c,texture2d<float> copy,
                        texture2d<float> grid, texture2d<float,access::write> dst,
                        constant Config& b [[buffer(0)]],uint2 t [[thread_position_in_grid]]) {
    float2 p=float2(t)+.5f;
    float3 color=grid.sample(px,p*.125f).rgb;
    if(b.radius>=0.f) {
        float2 d=abs(p-.5f*(b.rect.xy+b.rect.zw))-.5f*(b.rect.zw-b.rect.xy)+b.radius;
        float dist=length(max(d,0.f))+min(max(d.x,d.y),0.f)-b.radius;
        if(dist>-.5f) {
            float3 original=b.fromCopy ? copy.read(t).rgb : decode(y,c,p,b);
            color=mix(color,original,smoothstep(-.5f,.5f,dist));
        }
    }
    dst.write(float4(color,1),t);
}
)METAL";
