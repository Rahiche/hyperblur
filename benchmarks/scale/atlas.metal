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

// Same shuffled strata and guard cells as hyperblur_sparse.frag. Compute
// Euclidean remainders even in the top and left guard cells.
inline int4 shuffled_offsets(int2 t) {
    int4 s=(t.x*int4(37,101,53,73)+t.y*int4(59,29,113,47)+int4(5,17,83,131))%251;
    s=(s*s+int4(23,37,47,53))%251;
    return (s*s)%251;
}

kernel void shuffled_reduce(texture2d<half> src [[texture(0)]],
                            texture2d<half,access::write> dst [[texture(1)]],
                            constant BlurParams& p [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    int2 tile=int2(gid)-2;
    int4 u=shuffled_offsets(tile), v=shuffled_offsets(tile.yx+int2(67,97));
    int step=p.sparseMode==8?2:1;
    half4 sum=0;
    for(int j=0;j*step<4;j++) {
        for(int i=0;i<4;i++) {
            int x=4*i+((j*step+u[i])&3);
            int y=4*j*step+((i*step+v[j])&(4*step-1));
            sum+=src.sample(linPixSampler,float2(tile*32+int2(x,y)*2+1));
        }
    }
    dst.write(sum*(step==2?0.125h:0.0625h),gid);
}

constant ushort minimaxRows[16]={6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0};
constant ushort minimaxPhase[16]={0,15,6,9,3,12,5,10,13,2,11,4,14,1,8,7};
kernel void minimax_reduce(texture2d<half> src [[texture(0)]],
                           texture2d<half,access::write> dst [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    int2 tile=int2(gid)-2;
    ushort s=minimaxPhase[4*(uint(tile.x)&3u)+(uint(tile.y)&3u)];
    half4 sum=0;
    #pragma unroll
    for (int i=0;i<16;i++) {
        int j=minimaxRows[i]^s;
        sum+=src.sample(linPixSampler,float2(tile*32+int2(j,i)*2+1));
    }
    dst.write(sum*0.0625h,gid);
}
