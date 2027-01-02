#include <metal_stdlib>
using namespace metal;
constexpr sampler linearSampler(coord::pixel,address::clamp_to_edge,filter::linear);
#define PAIR texture2d<float,access::sample> a [[texture(0)]],texture2d<float,access::write> b [[texture(1)]],uint2 p [[thread_position_in_grid]]
#define at(...) a.sample(linearSampler,__VA_ARGS__)
kernel void box4(PAIR){
    float2 u=(float2(p)-4)*4+1;
    float4 v=at(u)+at(u+float2(2,0))+at(u+float2(0,2))+at(u+2);
    b.write(v*.25f,p);
}
kernel void tent4(PAIR){
    constexpr float d[4]={-.75f,1.083333333f,2.916666667f,4.75f};
    constexpr float w[4]={.125f,.375f,.375f,.125f};
    float2 u=(float2(p)-4)*4;
    float4 v=0;
    for(int j=0;j<4;j++)for(int i=0;i<4;i++)v+=w[i]*w[j]*at(u+float2(d[i],d[j]));
    b.write(v,p);
}
kernel void project16(PAIR){
    constexpr float d[5]={-1.75f,.125f,2,3.875f,5.75f};
    constexpr float w[5]={.0625f,.25f,.375f,.25f,.0625f};
    float2 u=(float2(p)-2)*4+4;
    float4 v=0;
    for(int j=0;j<5;j++)for(int i=0;i<5;i++)v+=w[i]*w[j]*at(u+float2(d[i],d[j]));
    b.write(v,p);
}
kernel void box16(PAIR){
    float2 u=(float2(p)-2)*16+1;
    float4 v=0;
    for(int j=0;j<8;j++)for(int i=0;i<8;i++)v+=at(u+float2(2*i,2*j));
    b.write(v/64,p);
}
struct Taps{int n;float scale;float2 weights[96];};
template<bool X> inline float4 blur(texture2d<float,access::sample> a,uint2 p,constant Taps &f){
    int i=X?p.x:p.y;
    int k=(i-1)*(f.scale==1?2:1);
    int base=(k>>1)+2;
    float4 v=0;
    constant float2 *row=f.weights+48*(k&1);
    for(int j=0;j<f.n;j++){
        float2 q=row[j];
        float2 xy=X?float2(base+q.x,p.y+.5f):float2(p.x+.5f,base+q.x);
        v+=q.y*at(xy);
    }
    return v;
}
kernel void alongX(PAIR,constant Taps& f [[buffer(0)]]){b.write(blur<true>(a,p,f),p);}
kernel void alongY(PAIR,constant Taps& f [[buffer(0)]]){b.write(blur<false>(a,p,f),p);}
kernel void finish(PAIR,constant Taps& f [[buffer(0)]]){
    b.write(at(1+(float2(p)+.5f)*(f.scale/16.f)),p);
}
