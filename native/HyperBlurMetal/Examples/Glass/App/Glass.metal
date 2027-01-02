#include <metal_stdlib>
using namespace metal;

constexpr sampler photo(coord::normalized, filter::linear, address::clamp_to_edge);

// Two independently moving photographs and a diagonal reveal, like a timeline
// transition. The focus effect applies after the animation and its cut line.
kernel void timeline(texture2d<half> a, texture2d<half> b, texture2d<half, access::write> out,
                     constant float4 &pose, uint2 p [[thread_position_in_grid]]) {
    float2 uv = (float2(p)+.5f)/float2(out.get_width(),out.get_height());
    if (pose.w > 1.5f) {
        float z = (p.x<out.get_width()/2 ? float(p.x%7<3) : float(((p.x/3+p.y/3)%2)==0));
        float l = (p.y%29==0 || p.x%57==0) ? 1.f:0.f;
        out.write(half4(half(z),half(l),half(.5f+.5f*cos(.72f*float(p.x)+pose.x)),1.h),p);return;
    }
    if (pose.w > .5f) { out.write(half4(half3(uv.x>=.5f ? 1.h:0.h),1.h),p); return; }
    float2 va = (uv-.5f)*(.87f+.06f*pose.x)+.5f+float2(.03f*pose.y, .02f*pose.x);
    float2 vb = (uv-.5f)*(.85f-.08f*pose.x)+.5f-float2(.03f*pose.y, .02f*pose.x);
    float cut = uv.x+.14f*(uv.y-.5f)-(.5f+.74f*pose.z);
    half w = half(smoothstep(-.01f,.01f,cut));
    out.write(mix(a.sample(photo,va),b.sample(photo,vb),w),p);
}

kernel void iris(texture2d<half,access::write> out,constant float4 &pose,uint2 p [[thread_position_in_grid]]) {
    float2 uv=(float2(p)+.5f)/float2(out.get_width(),out.get_height());
    float2 q=(uv-.5f-float2(.13f*pose.x,.08f*pose.y))*float2(1.35f,1);
    out.write(half4(smoothstep(.15f,.54f,length(q))),p);
}
// Independent reference, computed only after timing. One actual discrete
// Gaussian per location. No pyramid, strength stack or interpolation.
kernel void truth(texture2d<float,access::read> source,texture2d<half> mask,
                  device float4 *values,constant float4 &config,uint id [[thread_position_in_grid]]){
    uint2 size=uint2(source.get_width(),source.get_height());
    uint2 tile=uint2(id%64,id/64);
    uint r=id*747796405u+2891336453u;
    r=((r>>((r>>28u)+4u))^r)*277803737u;
    uint2 p=uint2((float2(tile)+float2(r&65535u,r>>16u)/65536.f)*float2(size)/float2(64,32));
    p=min(p,size-1);
    float2 uv=(float2(p)+.5f)/float2(size);
    float a=config.w==0 ? smoothstep(.062f,.44f,abs(uv.y-config.x-config.y*(uv.x-.5f)))
                         : float(mask.sample(photo,uv).r);
    float s=60*a;
    float3 color=source.read(p).rgb;
    if(s>.2f){
        int n=int(ceil(s*3.75f));
        float inv=-.5f/(s*s);
        float4 acc=0;
        for(int j=-n;j<=n;j++){
            int y=clamp(int(p.y)+j,0,int(size.y)-1);
            float4 line=0;
            for(int i=-n;i<=n;i++){
                int x=clamp(int(p.x)+i,0,int(size.x)-1);
                line+=float4(source.read(uint2(x,y)).rgb,1)*exp(float(i*i)*inv);
            }
            acc+=line*exp(float(j*j)*inv);
        }
        color=acc.rgb/acc.w;
    }
    values[id]=float4(color.bgr*255.f,float(p.y*size.x+p.x));
}
