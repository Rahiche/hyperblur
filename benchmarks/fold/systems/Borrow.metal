// The private destination is dead until the final dispatch. Use two small
// rectangles in it as a fixed-point surface. Decoding is affine: a hardware
// bilinear read from each rectangle is enough even at a carry boundary.
inline void splitWrite(texture2d<half,access::write> d,uint2 i,float4 v) {
    float4 z=saturate(v)*255.f;
    float4 hi=floor(z);
    d.write(half4(hi/255.f),i);
    d.write(half4(z-hi),i+uint2(d.get_width()/2,0));
}
inline float4 splitRead(texture2d<float> s,float2 p) {
    return s.sample(lin,p)+s.sample(lin,p+float2(s.get_width()/2,0))/255.f;
}
kernel void splitTent(texture2d<half> s, texture2d<half,access::write> d, uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)*4-14;
    constexpr float a=.5f+107.f/256, b=2.5f+65.f/256;
    half4 v=9.h*four(s,p,a,a)+3.h*(four(s,p,a,b)+four(s,p,b,a))+four(s,p,b,b);
    splitWrite(d,i,float4(v)/64.f);
}
kernel void splitArea(texture2d<float> s, texture2d<half,access::write> d, uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)*2;
    float2 a(.75f,.75f),b(.75f,-.75f);
    float2 hi=float2((uint2(s.get_width(),s.get_height())+3)/4+8)-.5f;
    float4 v=splitRead(s,clamp(p+a,.5f,hi))+splitRead(s,clamp(p-a,.5f,hi))
            +splitRead(s,clamp(p+b,.5f,hi))+splitRead(s,clamp(p-b,.5f,hi));
    d.write(half4(v*.25f),i);
}
kernel void splitReduce(texture2d<half> s, texture2d<half,access::write> d, uint2 i [[thread_position_in_grid]]) {
    float2 p=2.f*float2(i)-1.5f;
    float4 v=diagonals(s,p,.25f)+diagonals(s,p,1.25f);
    v+=diagonals(s,p,float2(.25f,1.25f))+diagonals(s,p,float2(1.25f,.25f));
    splitWrite(d,i,v/16.f);
}
kernel void splitX(texture2d<float> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    float4 v=0;
    for(int j=0;j<p.count;++j) {
        float2 t=p.taps[j];
        float x=clamp(float(i.x)+1.5f+t.x,.5f,float((s.get_width()+15)/16+5)-.5f);
        v+=t.y*splitRead(s,float2(x,float(i.y)+.5f));
    }
    d.write(half4(v),i);
}
kernel void splitY(texture2d<half> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    splitWrite(d,i,float4(tileAxis<false>(s,i,p,(d.get_height()+15)/16+5)));
}
kernel void splitLift(texture2d<float> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    float2 q=float2(i)*.5f+1.f;
    float2 a=select(float2(0),float2(.25f),bool2(i&1u)), b=float2(a.x,-a.y);
    float4 v=splitRead(s,q+a)+splitRead(s,q-a)+splitRead(s,q+b)+splitRead(s,q-b);
    d.write(half4(v*.25f),i);
}

kernel void movingSquare(texture2d<half> unused,texture2d<half,access::write> d,constant float4& p,uint2 i [[thread_position_in_grid]]) {
    float2 z=abs(float2(i)-p.xy);
    half value=half(all(z<=31.f));
    d.write(half4(value,value,value,value),i);
}
