#include "../metal/shaders.metal"

// The offscreen renderer uses the same reduction, residual and cubic kernels
// as the benchmark. All coordinates are in physical pixels at the target size.
struct Demo {
    int scene, layout, frame, count;
};

float disk(float2 p, float radius) {
    return 1.0f - smoothstep(radius-.001f, radius+.001f, length(p));
}

kernel void scene_frame(texture2d<half, access::sample> photo [[texture(0)]],
                        texture2d<half, access::write> dst [[texture(1)]],
                        constant Demo& d [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    float2 size(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid)+0.5)/size;
    float2 p = (uv-.5)*float2(size.x/size.y, 1);
    float t = 6.2831853f * d.frame/d.count;
    float3 c;
    if (d.scene<2) {
        float zoom = .79 + .055*cos(t);
        float2 off = float2(.084*sin(t), .049*sin(t+.7));
        c = float3(photo.sample(linSampler,(uv-.5)*zoom+.5+off).rgb);
    } else if (d.scene==2) {
        // Slowly moving contour bands with fine engraved lines.
        p.x+=.23*sin(t); p.y+=.12*cos(t);
        float f = p.y + .2*sin(3*p.x+1.2*cos(t)+1.6*p.y) + .084*sin(7*p.x-2*p.y+t);
        float band = .5+.5*cos(11*f+1.6*p.x);
        c = mix(float3(.018,.04,.14),float3(.33,.12,.94),smoothstep(0.,.9,band));
        c = mix(c, float3(.06,.88,.91),smoothstep(.55,1.,band)*smoothstep(-.8,.55,p.x+.2*sin(t)));
        c = mix(c,float3(1,.47,.25),smoothstep(.45,1.,sin(f*8-p.x*2.4)));
        c += .14*pow(.5+.5*cos(f*284),8.0f) + .22*pow(.5+.5*sin(f*48),12.0f);
    } else if (d.scene==3) {
        c = float3(.02,.04,.1) + .18*uv.y*float3(.3,.2,.82);
        for(int n=0;n<15;++n) {
            float i=float(n);
            float2 pos = float2(.75*sin(2.35*i+t), .38*cos(4.7*i-t));
            float2 v=p-pos;
            float r=.07+.095*(.5+.5*sin(i*12.34));
            float3 color=.52+.45*cos(float3(.3,2.5,4.6)+i*1.7);
            float h=length(v)/r;
            c += .16*color*exp(-h*h*.45);
            c=mix(c,color*mix(.5,1.14,clamp(.5-.4*v.y/r,0.,1.))+.13*pow(min(1.f,h),6.f),
                  disk(v,r)*.94);
        }
    } else if (d.scene==10) {
        // Occlude and reveal tiny bright controls while scrolling a patterned page.
        float2 q=float2(uv.x*5,uv.y*8+3.0*sin(t));
        float2 cell=fract(q);
        float2 id=floor(q);
        float h=fract(sin(dot(id,float2(1.3,93.4)))*152.64);
        float3 ink=.59+.4*cos(6.28*h+float3(0,2.1,4.2));
        c=mix(float3(.02,.04,.09),float3(.06,.13,.2),uv.y);
        if(cell.x>.035 && cell.x<.965 && cell.y>.06 && cell.y<.94) {
            c+=ink*.15;
            if (cell.x<.24 && cell.x>.08 && cell.y>.27 && cell.y<.73) c=ink;
            if (cell.x>.3 && cell.x<.64+h*.26 && cell.y>.31 && cell.y<.42) c=.86;
            if (cell.x>.3 && cell.x<.5+h*.38 && cell.y>.56 && cell.y<.72)
                c+=.5*step(.33f,fract((gid.x+floor(cell.y*36))*0.2));
        }
        if (gid.x%96==0 || (int(gid.y+size.y*.375*sin(t))%32)==0) c+=.32;
    } else if (d.scene==11) {
        c=mix(float3(.025,.04,.14),float3(.04,.17,.2),uv.x);
        float a=16+74*sin(t);
        float edge=min(float(gid.x),size.x-1-gid.x);
        if(abs(edge-a)<12) c=float3(1,.73,.20);
        if(abs(edge-220-84*cos(t))<60) c=float3(.15,.82,1.);
        c+=.38*disk(p-float2(.0,.22*cos(t)),.24);
    } else {
        float r=length(p+float2(.21*sin(t), .14*cos(t)));
        float k=0.5+0.5*cos(r*r*size.y*.83+2*t);
        c=mix(float3(.035,.06,.12),.65+.33*cos(float3(0,2,4)+r*4),k);
    }
    dst.write(half4(half3(c),1),gid);
}

inline float box_distance(float2 p, float2 halfSize, float r) {
    float2 q = abs(p) - halfSize + r;
    return length(max(q,0.0f))+min(max(q.x,q.y),0.0f)-r;
}

kernel void compose_frame(texture2d<half, access::read> source [[texture(0)]],
                          texture2d<half, access::read> first [[texture(1)]],
                          texture2d<half, access::read> second [[texture(2)]],
                          texture2d<half, access::read> third [[texture(3)]],
                          texture2d<half, access::write> dst [[texture(4)]],
                          constant Demo& d [[buffer(0)]],
                          uint2 gid [[thread_position_in_grid]]) {
    uint w=dst.get_width(), h=dst.get_height();
    float2 uv=(float2(gid)+.5)/float2(w,h);
    float2 p=(uv-.5)*float2(float(w)/h,1);
    float time=float(d.frame)/d.count, t=time*6.2831853;
    float3 c=float3(source.read(gid).rgb);
    float3 accent(.39,.96,.88);
    if(d.layout==0) {
        float edge=.5+.35*sin(t);
        if(uv.x>edge) c=float3(first.read(gid).rgb);
        if(abs(uv.x-edge)<.0008f) c=accent;
    } else if (d.layout==1 || d.layout==4) {
        float dist;
        if (d.layout==1) {
            float2 q=p-float2(.31*sin(t),.06*cos(t));
            dist=box_distance(q,float2(.42,.25),.052);
        } else {
            float2 q=p-float2(.04*sin(t),.018*cos(t));
            float2 span(.402,.244);
            float2 idx=clamp(floor(q/span+float2(2,1.5)),float2(0),float2(3,2));
            dist=box_distance(q-(idx-float2(1.5,1))*span,float2(.19,.108),.026);
        }
        float3 glass=float3(first.read(gid).rgb);
        c=mix(c,glass,1-smoothstep(-.001f,.001f,dist));
        c=mix(c,float3(1),.72*(1-smoothstep(.0003f,.0016f,abs(dist))));
    } else if(d.layout==2 || d.layout==5) {
        // Every panel shows the same 1:1 crop from the same frame.
        uint part=gid.x/(w/3);
        uint2 at=uint2(gid.x%(w/3)+w/3,gid.y);
        c=part==0 ? float3(first.read(at).rgb) :
          part==1 ? float3(second.read(at).rgb) : float3(third.read(at).rgb);
        if (d.layout==5) c=min(c*7,1.f);
        if(gid.x%(w/3)<w/960 && part>0) c=accent;
    } else if(d.layout==3) {
        // Same left half in both panes. Keep x=0 visible on each side.
        uint2 at=uint2(gid.x%(w/2),gid.y);
        c=gid.x<w/2?float3(first.read(at).rgb):float3(second.read(at).rgb);
        if(abs(int(gid.x)-int(w/2))<int(w/1280)) c=accent;
    } else if(d.layout==6) {
        uint part=gid.x/(w/3);
        uint2 at=uint2(gid.x%(w/3)+w/3,gid.y);
        float3 a=float3(first.read(at).rgb), b=float3(second.read(at).rgb);
        c=part==0 ? a : part==1 ? b : min(1.f,abs(a-b)*24);
        if(gid.x%(w/3)<w/960 && part>0) c=accent;
    }
    // Static text is added by FFmpeg at output resolution.
    if(uv.y<.108 || uv.y>.928) c=float3(.028,.052,.094);
    if(abs(uv.y-.108)<.001) c=float3(.14,.22,.29);
    if(uv.y>.995) c=uv.x<=time?accent:float3(.1,.18,.26);
    dst.write(half4(half3(c),1),gid);
}
