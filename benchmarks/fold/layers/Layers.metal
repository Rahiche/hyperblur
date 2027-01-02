// Smaller footprint, same unit phase mass. 1,3,4,4,3,1 divided by 16.
// Its second moment is 1.75. This sacrifices subpixel point registration.
kernel void paneNine(texture2d<half> s, texture2d<half,access::write> d, uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)*4-14;
    float2 a(1.75f,0),b(0,1.75f);
    half4 cross=s.sample(lin,p+a)+s.sample(lin,p-a)+s.sample(lin,p+b)+s.sample(lin,p-b);
    d.write(.25h*s.sample(lin,p)+.125h*cross+.0625h*four(s,p,a.x,b.y),i);
}

kernel void backdropUI(texture2d<half> photo,texture2d<half,access::write> d,constant float4& c,uint2 i [[thread_position_in_grid]]) {
    float2 size=float2(d.get_width(),d.get_height()),uv=(float2(i)+.5f)/size;
    constexpr sampler norm(coord::normalized,filter::linear,address::clamp_to_edge);
    half3 rgb=photo.sample(norm,uv*.76f+c.xy).rgb;
    float2 p=uv*float2(1366,1024);
    float y=p.y+c.z;
    float2 cell=float2(fmod(p.x,184.f),fmod(y,116.f));
    if(p.x<590 && cell.x>20 && cell.x<177 && cell.y>12 && cell.y<108) {
        rgb=mix(rgb,half3(.07h,.09h,.16h),.65h);
        if(distance(cell,float2(50,43))<18) rgb=half3(.17h,.83h,.77h);
        if(cell.x>27 && cell.x<135 && cell.y>70 && cell.y<96 && fmod(cell.y,10.f)<4) rgb=.95h;
    }
    if(abs(p.x-c.w)<2.f) rgb=half3(1,.7h,.15h);
    d.write(half4(rgb,1),i);
}

struct PanelUniforms { float4 scale, offset; float4 panel[3]; };
inline half3 glass(half3 rgb,texture2d<half> field,float2 p,float2 uv,float4 box,float scale,float offset,half3 tint) {
    float2 local=uv-box.xy;
    float2 q=abs(local)-box.zw+20.f;
    float dist=length(max(q,0.f))+min(max(q.x,q.y),0.f)-20.f;
    if (dist>1.f) return rgb;
    half3 backdrop=field.sample(lin,p*scale+offset).rgb;
    half3 material=mix(backdrop,tint,.24h);
    float2 k=local+box.zw;
    if (dist>-1.f) material=mix(material,half3(1),.43h);
    if (k.y>22 && k.y<40 && k.x>25 && k.x<134) material=.96h;
    if (k.y>56 && k.y<2*box.w-16 && k.x>24 && k.x<2*box.z-24) {
        float row=fmod(k.y-56,56.f);
        if (distance(float2(k.x,row),float2(41,26))<12) material=tint;
        if (row>17 && row<24 && k.x>66 && k.x<box.z*1.13f) material=.95h;
        if (row>30 && row<34 && k.x>66 && k.x<box.z*1.6f) material=mix(material,half3(1),.55h);
        if (row<1) material+=.12h;
    }
    return mix(rgb,material,half(.87f*saturate(.5f-dist)));
}
kernel void compositeUI(texture2d<half,access::read> src,texture2d<half,access::write> d,
                       texture2d<half> a,texture2d<half> b,texture2d<half> c,
                       constant PanelUniforms& u,uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)+.5f, uv=p*float2(1366,1024)/float2(d.get_width(),d.get_height());
    half3 v=src.read(i).rgb;
    v=glass(v,a,p,uv,u.panel[0],u.scale.x,u.offset.x,half3(.07h,.13h,.24h));
    v=glass(v,b,p,uv,u.panel[1],u.scale.y,u.offset.y,half3(.28h,.08h,.24h));
    v=glass(v,c,p,uv,u.panel[2],u.scale.z,u.offset.z,half3(.08h,.31h,.28h));
    d.write(half4(v,1),i);
}

// All panel grids have already sampled the unmodified destination.
// Only touch pixels in the union, in z order, with one writer per pixel.
kernel void overUI(texture2d<half,access::read_write> d,
                   texture2d<half> a,texture2d<half> b,texture2d<half> c,
                   constant PanelUniforms& u,uint2 i [[thread_position_in_grid]]) {
    float2 p=float2(i)+.5f, uv=p*float2(1366,1024)/float2(d.get_width(),d.get_height());
    bool in0=all(abs(uv-u.panel[0].xy)<u.panel[0].zw+1.f);
    bool in1=all(abs(uv-u.panel[1].xy)<u.panel[1].zw+1.f);
    bool in2=all(abs(uv-u.panel[2].xy)<u.panel[2].zw+1.f);
    if (!(in0 || in1 || in2)) return;
    half3 v=d.read(i).rgb;
    if(in0) v=glass(v,a,p,uv,u.panel[0],u.scale.x,u.offset.x,half3(.07h,.13h,.24h));
    if(in1) v=glass(v,b,p,uv,u.panel[1],u.scale.y,u.offset.y,half3(.28h,.08h,.24h));
    if(in2) v=glass(v,c,p,uv,u.panel[2],u.scale.z,u.offset.z,half3(.08h,.31h,.28h));
    d.write(half4(v,1),i);
}

// Offset the dispatch, not the filter origin. Motion across a dispatch
// boundary must leave every retained grid value unchanged.
kernel void paneX(texture2d<half> s,texture2d<half,access::write> d,
                  constant BridgePacket& p [[buffer(0)]], constant uint2& base [[buffer(1)]],uint2 j [[thread_position_in_grid]]) {
    uint2 i=j+base;
    d.write(bridgeAxis<true>(s,i,p),i);
}
kernel void paneY(texture2d<half> s,texture2d<half,access::write> d,
                  constant BridgePacket& p [[buffer(0)]], constant uint2& base [[buffer(1)]],uint2 j [[thread_position_in_grid]]) {
    uint2 i=j+base;
    d.write(bridgeAxis<false>(s,i,p),i);
}
kernel void paneLift(texture2d<half> s,texture2d<half,access::write> d,
                     constant BridgePacket& p [[buffer(0)]], constant uint2& base [[buffer(1)]],uint2 j [[thread_position_in_grid]]) {
    uint2 i=j+base;
    float2 q=float2(i)*.5f+1.f;
    float2 a=select(float2(0),float2(.25f),bool2(i&1u));
    d.write(four(s,q,a.x,a.y)*.25h,i);
}
