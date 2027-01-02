#include <metal_stdlib>
using namespace metal;

struct Viewport { float2 size; float2 crop; float4 orientation; };
struct Vertex { float4 position [[position]]; };
vertex Vertex glassVertex(uint id [[vertex_id]]) {
    return {float4(id == 2 ? 3.0 : -1.0, id == 1 ? 3.0 : -1.0, 0.0, 1.0)};
}
constexpr sampler linearEdge(filter::linear,address::clamp_to_edge);
float2 uv(float2 p, constant Viewport &v) {
    float2 u = (p/v.size - .5) * v.crop;
    return float2(dot(u,v.orientation.xy),dot(u,v.orientation.zw)) + .5;
}
float shine(float d, float width) {
    float t = d/width;
    return 1.0/(1.0+t*t);
}

fragment half4 glassFragment(Vertex vert [[stage_in]],
    constant Viewport &v [[buffer(0)]], constant float4 *balls [[buffer(1)]],
    device const uchar *cells [[buffer(2)]],
    texture2d<half> source [[texture(0)]], texture2d<half> blurred [[texture(1)]],
    texture2d<half> hud [[texture(2)]]) {
    float2 p = vert.position.xy;
    float2 q = p/v.size;
    uint2 tile = uint2(q*float2(24,16));
    device const uchar *cell = cells+(tile.y*24+tile.x)*101;
    float sdf=1e5, radius=1.;
    float2 normal=float2(0,0);
    for(uint j=1; j<=uint(cell[0]); j++) {
        float4 ball = balls[cell[j]];
        float2 delta = p-ball.xy;
        float len = max(length(delta),.0001);
        float d = len - ball.z;
        float k = .54*min(radius,ball.z);
        float h = saturate(.5+.5*(sdf-d)/k);
        sdf = mix(sdf,d,h)-k*h*(1.-h);
        normal = mix(normal,delta/len,h);
        radius = mix(radius,ball.z,h);
    }
    float3 sharp = float3(source.sample(linearEdge,uv(p,v)).rgb);
    float3 color=sharp;
    float unit = min(v.size.x,v.size.y)/760.;
    if(sdf < 0.28*radius+2.) {
        float shade = saturate(.55+.42*normal.y-.21*normal.x);
        color *= 1.-.42*shade*shine(max(0.,sdf-.02*radius),.105*radius);
        if(sdf < 1.1) {
            float z = max(0.,-sdf);
            float edge=saturate(1.-z/radius);
            float2 n=normal*rsqrt(dot(normal,normal)+.001);
            float2 radial = normal*edge;
            float a=dot(n,float2(-.48,-.877));
            float b=dot(n,float2(.83,.56));
            float rim = pow(edge,9.);
            float2 map = p - radial*radius*(.19 + .37*rim);
            float3 frost=float3(blurred.sample(linearEdge,uv(map,v)).rgb);
            float luminance=dot(frost,float3(.21,.72,.07));
            // Leave room for the rim on bright skies and backlit foliage.
            float light = smoothstep(.38, .98, luminance);
            frost = mix(float3(luminance), frost, 1.10) * (1.01 - .23 * light);
            frost += float3(.028,.041,.067) + float3(.041,.03,.062)*edge*edge;
            frost += float3(.06,.08,.085)*saturate(a)*edge;
            float2 bend=p - radial*radius*(.14+.99*rim);
            float2 split=n*(.5+radius*.016);
            float3 ref;
            ref.r=float(source.sample(linearEdge,uv(bend+split,v)).r);
            ref.g=float(source.sample(linearEdge,uv(bend,v)).g);
            ref.b=float(source.sample(linearEdge,uv(bend-split,v)).b);
            float3 glass = mix(frost,ref,.8*pow(edge,13.));
            glass *= 1.-.35*shine(z-.038*radius,.023*radius);
            float arc=pow(saturate(a),12.);
            float gleam=pow(saturate(b),10.);
            float3 mint=float3(.38,1.,.98), rose=float3(1.,.46,.83);
            float3 foil=mix(mint,rose,saturate(.5+.45*n.x-.32*n.y));
            float stroke=clamp(radius*.013,.74*unit,2.4*unit);
            glass += (.35+.47*abs(a))*foil*shine(z-stroke,stroke*.95);
            glass += float3(.91,.99,1.)*(.84*arc+.62*gleam)*shine(z-radius*.053,radius*.026);
            glass += float3(.66,.85,1.)*shine(z-radius*.099,radius*.062)*arc*.42;
            glass += mint*.54*pow(saturate(dot(n,float2(-.77,.638))),18.)*shine(z-.074*radius,.034*radius);
            glass += .15*foil*pow(edge,4.);
            color=mix(color,glass,1.-smoothstep(-.86,.66,sdf));
        }
    }
    // Subtle contrast falloff beneath the instruments.
    color *= 1.0 - .29*pow(abs(q.y*2.-1.),5.);
    half4 ink = hud.sample(linearEdge,q);
    return half4(half3(color)*(1.h-ink.a)+ink.rgb,1.h);
}
