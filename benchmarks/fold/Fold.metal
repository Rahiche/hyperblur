#include <metal_stdlib>
using namespace metal;
constexpr sampler lin(coord::pixel, filter::linear, address::clamp_to_edge);

inline half4 four(texture2d<half> s,float2 p,float a,float b) {
    float2 u(a,b),v(a,-b);
    return (s.sample(lin,p+u)+s.sample(lin,p-u))+(s.sample(lin,p+v)+s.sample(lin,p-v));
}

kernel void tent(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)*4-14;
    constexpr float a=11.f/12.f,b=2.75f;
    d.write((9.h*four(s,p,a,a)+3.h*(four(s,p,a,b)+four(s,p,b,a))+four(s,p,b,b))*(1.h/64.h),i);
}

// First knot at -64. Both end knots must be fully clamped before
// switching to the coarse grid. The extra halo is cheap here.
kernel void area(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    d.write(.25h*four(s,float2(i)*2-12,.75,.75),i);
}

kernel void restrict4(texture2d<half> s,texture2d<half,access::write> d,uint2 i [[thread_position_in_grid]]) {
    constexpr float pos[]={-6.f+4.f/5,-4.f+20.f/30,-2.f+40.f/71,40.f/84,2.f+20.f/51,4.f+4.f/14,6};
    constexpr float wt[]={5,30,71,84,51,14,1};
    float2 p=float2(i)*4-15.5f; // coarse knot zero at index 6
    float4 sum=0;
    for(int y=0;y<7;y++)
        for(int x=0;x<7;x++)
            sum+=float4(s.sample(lin,p+float2(pos[x],pos[y])))*(wt[x]*wt[y]);
    d.write(half4(sum/65536.f),i);
}

struct Plan { int count, coarse; float refine, inv; float2 weights[128]; };
template<bool X>
inline half4 axis(texture2d<half> s,uint2 i,constant Plan& c) {
    int k=(int(X?i.x:i.y)-1)*max(c.coarse,1);
    int phase=k&3;
    float x=float(c.coarse ? (k>>2)+6 : k+8)+.5f;
    float4 sum=0;
    for(int j=0;j<c.count;j++){
        float2 t=c.weights[phase*32+j];
        float2 q=X ? float2(x+t.x,i.y+.5f) : float2(i.x+.5f,x+t.x);
        sum+=float4(s.sample(lin,q))*t.y;
    }
    return half4(sum);
}
kernel void horizontal(texture2d<half> s,texture2d<half,access::write> d,constant Plan& c,uint2 i [[thread_position_in_grid]]) {
    d.write(axis<true>(s,i,c),i);
}
kernel void vertical(texture2d<half> s,texture2d<half,access::write> d,constant Plan& c,uint2 i [[thread_position_in_grid]]) {
    d.write(axis<false>(s,i,c),i);
}
kernel void subdivide(texture2d<half> s,texture2d<half,access::write> d,constant Plan& c,uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)*.5f+1.5f;
    float2 a=select(float2(.25f*c.refine),float2(0),bool2(i&1u));
    d.write(.25h*four(s,p,a.x,a.y),i);
}
kernel void expandGrid(texture2d<half> s,texture2d<half,access::write> d,constant Plan& c,uint2 i [[thread_position_in_grid]]) {
    d.write(s.sample(lin,(float2(i)+.5f)*c.inv+(c.refine>0?.5f:1.5f)),i);
}

// Laboratory stimuli. The photo is translated without changing the blur grid.
kernel void scene(texture2d<half> s,texture2d<half,access::write> d,constant float4& c,uint2 i [[thread_position_in_grid]]) {
    float2 size=float2(d.get_width(),d.get_height()), tex=float2(s.get_width(),s.get_height());
    float2 p=float2(i)+.5f, uv=p/size;
    float t=c.x;
    float2 q=(p-size*.5f)*min(tex.x/size.x,tex.y/size.y)*.80f+tex*(.5f+.094f*float2(sin(.63f*t),cos(.47f*t)));
    half4 color=s.sample(lin,q);
    if(c.y>1.5f){
        float2 center=size*(.5f+.25f*float2(cos(t),sin(1.5f*t)));
        float r=distance(p,center);
        float stripe=fract((p.x+32*t)/31.f);
        float ring=abs(r-size.y*.21f);
        color=mix(half4(.024h,.032h,.08h,1),half4(.12h,.76h,.92h,1),half(stripe<.22f));
        if(uv.y<.45f) color=half4(.024h,.032h,.08h,1);
        if(ring<5||r<14) color=half4(1,.85h,.43h,1);
        if(p.x>center.x+size.x*.15f) color=half4(1);
    }
    d.write(color,i);
}
kernel void probe(texture2d<half> s,texture2d<half,access::write> d,constant float4& c,uint2 i [[thread_position_in_grid]]) {
    float2 delta=float2(i)-c.xy;
    float2 point=saturate(1-abs(delta));
    float comb=saturate(1.f-abs(delta.x-8.f*round(delta.x/8.f)));
    d.write(half4(saturate(delta.x+1),point.x, c.z>0 ? point.x*point.y : comb,1),i);
}
kernel void present(texture2d<half,access::read> s,texture2d<half,access::write> d,
                    texture2d<half,access::read> b,constant float4& c,uint2 i [[thread_position_in_grid]]) {
    float u=float(i.x)-c.x*float(d.get_width());
    d.write(abs(u)<1 && c.x>0 ? half4(1) : u<0 ? b.read(i) : s.read(i),i);
}



// Independent clamped, full-resolution reference for the photo checks.
kernel void referenceAxis(texture2d<float,access::read> src, texture2d<float,access::write> dst,
                          constant float4& cfg, uint2 i [[thread_position_in_grid]]) {
    int2 size=int2(src.get_width(),src.get_height());
    int2 axis=cfg.y>0 ? int2(0,1):int2(1,0);
    float4 value=0;
    float weight=0;
    int n=int(ceil(cfg.x*5));
    for(int j=-n;j<=n;j++){
        float f=float(j)/cfg.x;
        float w=exp(-.5f*f*f);
        weight+=w;
        value+=w*src.read(uint2(clamp(int2(i)+j*axis,0,size-1)));
    }
    dst.write(value/weight,i);
}
