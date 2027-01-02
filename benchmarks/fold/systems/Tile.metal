// Deposit 34 x 34 tent values for 16 x 16 restriction knots.
// Only the two overlapping rows/columns are recomputed across tiles.
template<bool quick>
inline void deposit(texture2d<half> s, texture2d<half,access::write> d,
                    uint2 g, uint2 t, threadgroup half4 *q) {
    int2 base = int2(g)*32-6;
    for (uint j=t.y*16+t.x; j<34*34; j+=256) {
        float2 p=float2(base+int2(j%34,j/34))*4-14;
        if (quick) {
            // Mass-preserving 1,3,4,4,3,1. First moment error up to half a pixel.
            float2 a(1.75f,0), b(0,1.75f);
            half4 v=s.sample(lin,p+a)+s.sample(lin,p-a)+s.sample(lin,p+b)+s.sample(lin,p-b);
            q[j]=.25h*s.sample(lin,p)+.125h*v+.0625h*four(s,p,a.x,b.y);
        } else {
            constexpr float a=.5f+107.f/256, b=2.5f+65.f/256;
            q[j]=(9.h*four(s,p,a,a)+3.h*(four(s,p,a,b)+four(s,p,b,a))+four(s,p,b,b))*(1.h/64.h);
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint2 i=g*16+t;
    if (i.x>=d.get_width() || i.y>=d.get_height()) return;
    float4 total=0;
    for (uint k=0;k<4;k++) {
        uint j=(2*t.y+k)*34+2*t.x;
        total+=(float4(q[j])+3.f*(float4(q[j+1])+float4(q[j+2]))+float4(q[j+3]))*
               ((k==1 || k==2)?3.f:1.f);
    }
    d.write(half4(total/64.f),i);
}
kernel void tileDeposit(texture2d<half> s, texture2d<half,access::write> d,
                        uint2 g [[threadgroup_position_in_grid]], uint2 t [[thread_position_in_threadgroup]]) {
    threadgroup half4 q[34*34];
    deposit<false>(s,d,g,t,q);
}
kernel void tileQuick(texture2d<half> s, texture2d<half,access::write> d,
                      uint2 g [[threadgroup_position_in_grid]], uint2 t [[thread_position_in_threadgroup]]) {
    threadgroup half4 q[34*34];
    deposit<true>(s,d,g,t,q);
}
// B's first knot is -32. X writes the upper-left rectangle of A.
// Y must replicate its final valid row, never read the unused tail.
template<bool X> inline half4 tileAxis(texture2d<half> s, uint2 i, constant BridgePacket& p, uint height) {
    float2 q=float2(i)+.5f;
    float4 v=0;
    for(int j=0;j<p.count;++j) {
        float2 t=p.taps[j];
        float2 pos=X ? q+float2(1+t.x,0) : float2(q.x,min(q.y+1+t.x,float(height)-.5f));
        v+=t.y*float4(s.sample(lin,pos));
    }
    return half4(v);
}
kernel void tileX(texture2d<half> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    d.write(tileAxis<true>(s,i,p,0),i);
}
kernel void tileY(texture2d<half> s,texture2d<half,access::write> d,constant BridgePacket& p,uint2 i [[thread_position_in_grid]]) {
    d.write(tileAxis<false>(s,i,p,d.get_height()),i);
}
kernel void desktopScene(texture2d<half> unused,texture2d<half,access::write> d,constant float4& p,uint2 i [[thread_position_in_grid]]) {
    float2 z=float2(i)+.5f;
    float2 uv=z/float2(d.get_width(),d.get_height());
    float3 rgb;
    if(p.y==0) {
        // Scrolling list with fine strokes and thin separators.
        float y=z.y+p.x*1.37f, row=floor(y/112);
        float x=fmod(z.x,512.f), v=fmod(y,112.f);
        float3 icon=.5f+.48f*cos(row+float3(1,3,5));
        float lines=step(114.f,x)*step(x,455.f-120.f*fract(.37f*row))*step(24.f,v)*step(v,88.f)
                     *step(fmod(v,21.f),10.f)*step(fmod(x,9.f),6.f);
        rgb=mix(float3(.95f),float3(.08f),lines);
        rgb=mix(rgb,icon,saturate(36.f-distance(float2(x,v),float2(58,56))));
        if(v<1 || x<2) rgb=.24f;
    } else if (p.y==1) {
        // Thin diagonal lines, bright moving points and high-contrast steps.
        float2 u=z+float2(.43f,.77f)*p.x;
        float r=distance(fmod(u,float2(151,167)),float2(75,83));
        rgb=float3(saturate(7-r),step(fmod(u.x+u.y,31.f),2.f),step(.5f,fract((u.x-u.y)*.003f)));
    } else {
        rgb=.5f+.49f*sin(uv.xyx*float3(6,11,8)+p.x*.022f);
        if (i.x==0||i.y==0||i.x+1==d.get_width()||i.y+1==d.get_height()) rgb=0;
    }
    d.write(half4(half3(rgb),1),i);
}

// Direct deposition on a grid spaced eight pixels apart. In units of
// 1/256 texel, 7*119 - 65 = 3*256, 5*116 - 3*108 = 256.
// These constraints make the two coefficients for every pixel phase sum
// to exactly 1/8 before half arithmetic. The realized variance is 10.76953125.
kernel void directEight(texture2d<half> s, texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    constexpr float r[]={.5f+119.f/256,2.5f+116.f/256,4.5f+108.f/256,6.5f+65.f/256};
    float2 p=float2(i)*8-16;
    float4 sum=0;
    #pragma clang loop unroll(full)
    for (int j=0;j<4;j++) {
        half4 row=7.h*four(s,p,r[0],r[j])+5.h*four(s,p,r[1],r[j])
                 +3.h*four(s,p,r[2],r[j])+four(s,p,r[3],r[j]);
        sum+=float4(row)*float(7-2*j);
    }
    d.write(half4(sum/1024.f),i);
}
// A starts at -16 rather than -32. Clamp on the fully replicated knots.
kernel void reduceEight(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    float2 p=2.f*float2(i)-1.5f;
    float4 v=diagonals(s,p,.25f)+diagonals(s,p,1.25f);
    v+=diagonals(s,p,float2(.25f,1.25f))+diagonals(s,p,float2(1.25f,.25f));
    d.write(half4(v/16.f),i);
}
