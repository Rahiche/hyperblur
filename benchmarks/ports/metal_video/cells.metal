
// Appended to video.metal only for the composition study. Both pipelines
// draw the entire video into the same RGBA8 target as the compute control.
struct GlassVertex {
    float4 position [[position]];
    float2 id [[flat]];
    float2 offset [[flat]];
    float2 radiusDepth [[flat]];
};
inline GlassVertex pose(float2 id, float time) {
    float ph=time*M_PI_F+dot(id,float2(.79f,2.15f));
    float c=cos(.5f*ph);
    return {float4(0), id, .075f*float2(cos(ph),sin(ph)),
            float2(.17f+.055f*c,1.999f*(1+c))};
}
vertex GlassVertex glassCell(uint v [[vertex_id]], uint instance [[instance_id]],
                             constant float& time [[buffer(0)]]) {
    float2 id=float2(instance%10,instance/10);
    GlassVertex data=pose(id,time);
    float2 corner=float2(v&1u,v>>1);
    data.position=float4((id+corner)/float2(10,5)*2-1,0,1);
    return data;
}
vertex float4 wholeScreen(uint v [[vertex_id]]) {
    return float4(float2((v<<1)&2u, v&2u)*2-1,0,1);
}
inline float4 shadeGlass(float2 p, float2 cell, GlassVertex data,
                         float3 bg, texture3d<half> atlas) {
    float2 local=cell-data.id-.5f-data.offset;
    float a=data.radiusDepth.x, b=.174f;
    float f=dot(local,local)+a*a-sqrt(4*a*a*local.x*local.x+b*b*b*b);
    if (f<.005f && all(abs(local)<float2(.32f,.20f))) {
        float2 q=(p/32+2)/float2(atlas.get_width(),atlas.get_height());
        float3 blur=float3(atlas.sample(lin,float3(q,(data.radiusDepth.y+.5f)*.2f)).rgb);
        bg=mix(blur,bg,smoothstep(-.002f,.002f,f));
        bg=mix(bg,float3(.85f,.96f,1),.8f*(1-smoothstep(.001f,.005f,abs(f))));
    }
    return float4(bg,1);
}
// Control for changing the pipeline alone. Recompute the pair in each fragment.
fragment float4 glassPixel(float4 p [[position]], texture2d<float> y [[texture(0)]],
                           texture2d<float> uv [[texture(1)]], texture3d<half> atlas [[texture(3)]],
                           constant float& time [[buffer(0)]]) {
    float2 u=p.xy/float2(y.get_width(),y.get_height());
    float2 cell=float2(u.x,1-u.y)*float2(10,5);
    return shadeGlass(p.xy,cell,pose(floor(cell),time),decode(y,uv,p.xy),atlas);
}
fragment float4 glassInstance(GlassVertex data [[stage_in]], texture2d<float> y [[texture(0)]],
                              texture2d<float> uv [[texture(1)]],
                              texture2d<float,access::read> copy [[texture(2)]],
                              texture3d<half> atlas [[texture(3)]],
                              constant uint& mode [[buffer(1)]]) {
    float2 p=data.position.xy;
    float2 u=p/float2(y.get_width(),y.get_height());
    float3 bg=mode==1 ? copy.read(uint2(p)).rgb : decode(y,uv,p);
    return shadeGlass(p,float2(u.x,1-u.y)*float2(10,5),data,bg,atlas);
}

// Compare two compute draws on the same dense plane reduction. First
// specialize to a decoded source, then skip pose evaluation when the pixel
// is outside *every* allowed pose. The centre moves by at most .075 in
// either axis. The original rectangular clip extends by .32 and .20.
// Round the enclosing rectangle outwards to leave a float guard band.
template<bool skip>
inline float4 planePixel(texture2d<float> y, texture2d<float> uv, texture3d<half> atlas,
                         float time, uint2 p) {
    float2 point=float2(p)+.5f;
    float3 bg=decode(y,uv,point);
    float2 u=point/float2(y.get_width(),y.get_height());
    float2 cell=float2(u.x,1-u.y)*float2(10,5);
    float2 id=floor(cell);
    if (skip && any(abs(cell-id-.5f)>float2(.396f,.276f))) return float4(bg,1);
    return shadeGlass(point,cell,pose(id,time),bg,atlas);
}
kernel void planeDraw(texture2d<float> y, texture2d<float> uv, texture3d<half> atlas,
                      texture2d<float,access::write> out, constant float& time [[buffer(1)]],
                      uint2 p [[thread_position_in_grid]]) {
    out.write(planePixel<false>(y,uv,atlas,time,p),p);
}
kernel void boundedDraw(texture2d<float> y, texture2d<float> uv, texture3d<half> atlas,
                        texture2d<float,access::write> out, constant float& time [[buffer(1)]],
                        uint2 p [[thread_position_in_grid]]) {
    out.write(planePixel<true>(y,uv,atlas,time,p),p);
}
