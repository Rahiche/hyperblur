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
    texture2d<half> source [[texture(0)]], texture2d_array<half> blurred [[texture(1)]],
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
    // Progressive focus. Every slice contributes to the glow of the runway,
    // and each droplet refracts the same depth-dependent blur.
    float depth = abs(2.f*q.x-1.f);
    float layer = depth * float(blurred.get_array_size()-1);
    uint near = uint(layer), far = min(near+1, blurred.get_array_size()-1);
    float3 glow = mix(float3(blurred.sample(linearEdge,uv(p,v),near).rgb),
                      float3(blurred.sample(linearEdge,uv(p,v),far).rgb),fract(layer));
    float3 color = mix(sharp,glow,.095+.16*depth*depth);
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
            float3 frost = mix(float3(blurred.sample(linearEdge,uv(map,v),near).rgb),
                               float3(blurred.sample(linearEdge,uv(map,v),far).rgb),fract(layer));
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

// Light Run. Intersect a perspective ray with the tube and its inset guide
// rails. Each pixel uses continuous scene time, with no video sampling.
float laneNoise(float n) { return fract(52.982 * fract(n * .06711056)); }
float repeating(float x) { return abs(fract(x+.5)-.5); }

kernel void lightRun(texture2d<half,access::write> canvas [[texture(0)]],
                     constant float &time [[buffer(0)]],
                     uint2 pixel [[thread_position_in_grid]]) {
    const float2 size(canvas.get_width(),canvas.get_height());
    if(any(pixel >= uint2(size))) return;
    float2 xy = (float2(pixel)+.5-size*.5)/size.y;
    float2 center = float2(.188*sin(time*.85)+.063*sin(1.47*time),.116*cos(time*1.19));
    float2 p = xy-center;
    p += center*dot(p,p)*.46;
    float radius = max(length(p),.00001);
    float depth = .66/radius;
    float angle = atan2(p.y,p.x)*.15915494 + .071*sin(.83*time)
                + .028*sin(1.75*log(1.+depth)+time*.86);
    float z = depth + time*2.38;
    float speed = depth*depth/(size.y*.66);
    float edge = smoothstep(.018,.23,radius);
    float3 light = float3(.003,.005,.019);
    float3 ice = float3(.025,.69,1.);
    float3 rose = float3(1.,.045,.25);
    float3 amber = float3(1.,.4,.047);
    float3 indigo = float3(.25,.058,1.);
    float tint = .5+.5*cos(angle*12.56637+time*.46+depth*.43);
    float3 lamp = mix(ice,rose,smoothstep(.3,.64,tint));
    float3 fill = mix(indigo,amber,smoothstep(.65,.99,tint));
    float az = angle*16.;
    // Seams, long reflections in the panels, then illuminated segments.
    float arc = repeating(az);
    float gate = repeating(z*.298);
    float gleam = shine(gate-.09,.08);
    light += (.028+.09*gleam+.15*shine(arc-.44,.084))*mix(fill,lamp,.36);
    light *= .42+.58*smoothstep(.008,.045,arc);
    light += lamp*.52*shine(arc-.471,.007)*(.27+.73*gleam);
    light += fill*.17*shine(arc-.432,.009);
    float lip = (gate-.056)*3.35;
    float sw = max(.019,.57*speed);
    float ring = shine(lip,sw)*.019/sw;
    float notch = smoothstep(.013,.054,arc);
    float3 rim = mix(lamp,float3(.65,.85,1.),.14);
    light += rim*notch*(ring*2.4+.23*shine(lip,.105)+.1*gleam);
    light += rim*notch*shine(lip+.09,sw)*.012/sw;
    light += lamp*shine(lip,.5)*.125;
    light *= .6+.4*smoothstep(.0,.024,gate);
    // Broken ribbons and fine filaments streak past the camera at different depths.
    for(int j=0;j<3;j++){
        float layer = float(j);
        float count = 32.+32.*layer;
        float lane = angle*count+.33+layer*.2+.12*sin(2.*time+layer);
        float id = floor(lane);
        id -= count * floor(id / count);
        float h = laneNoise(id+51.*layer);
        float k = laneNoise(id*17.+56.*layer);
        float d = abs(fract(lane)-(.15+h*.7));
        float f = .74+1.18*k;
        float along = repeating((depth*(.95-.19*layer)+time*(2.38+.25*layer))*f*.24+h*7.);
        float spread = max(.008,.2*f*speed);
        float strength = .025+.115*k*k;
        float lit = 1.-smoothstep(strength-spread,strength+spread,along);
        float width = .009+.061*h*h*h;
        float resolved = max(width,count*.00016/radius);
        // Taper each glow before the angular cell wraps so it does not
        // leave a sharp travelling cut through the brightest filaments.
        float taper = smoothstep(0.,.155,.5-abs(fract(lane)-.5));
        float3 c = mix(lamp,fill,k);
        light += taper * c * (.112*shine(d,.205)+.41*shine(d,.07))*(.08+lit)*h;
        light += taper * (c+.16)*lit*(.35+3.2*k)*shine(d,resolved)*width/resolved;
    }
    // Pairs of white-blue edge rails, with colored spill on each side.
    float track = repeating(angle*4.+.12*sin(depth*.31+time*.87));
    float rail = abs(track-.24);
    light += lamp*shine(rail,.042)*.37;
    light += (float3(.28)+lamp)*shine(rail,.0055)*1.4;
    light += lamp*shine(rail-.016,.0017)*.88;
    float3 fog = mix(float3(.06,.17,.55),float3(.36,.064,.39),
                     .5+.5*sin(time*.69+6.28*angle));
    light = mix(fog,light,edge)+fog*shine(radius,.16)*.8;
    light += float3(.54,.79,1.)*shine(radius,.031)*3.6;
    light += float3(.31,.39,1.)*shine(p.y,.0028)*shine(p.x,.24)*.86;
    float3 color = 1.-exp(-light*1.24);
    color = pow(max(0.,color),float3(.79));
    canvas.write(half4(half3(color),1),pixel);
}
