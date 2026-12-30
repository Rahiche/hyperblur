#include "../metal/phase_study.metal"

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
        sum+=float4(input.sample(linSampler,pos+float2(t.x/input.get_width(),0)))*t.y;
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
        sum+=float4(input.sample(linSampler,pos+float3(0,t.x/input.get_height(),0)))*t.y;
    }
    output.write(half4(sum),p);
}

kernel void variable(texture3d<half> input [[texture(0)]],
                     texture2d<half,access::write> output [[texture(1)]],
                     texture2d<uint,access::read> radii [[texture(2)]],
                     constant Bank& b [[buffer(0)]],uint2 p [[thread_position_in_grid]]) {
    float2 xy=((float2(p)+.5f)/32+2)/float2(input.get_width(),input.get_height());
    float z=b.slice[radii.read(p).x];
    output.write(input.sample(linSampler,float3(xy,z)),p);
}
