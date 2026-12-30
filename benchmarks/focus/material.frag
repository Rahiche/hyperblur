#include <flutter/runtime_effect.glsl>
// Logical coordinate to design coordinate, then design to source grid.
uniform vec4 u_size;
uniform vec4 u_origin; // x0,y0,cos,sin
uniform vec4 u_curve; // a^2, b^4, inverse physical pixels per unit, mode
uniform vec4 u_blur; // sheet width,height,lower strip y,strip height
uniform vec2 u_t; // interpolation weight and calibration switch
uniform float u_offset;
uniform sampler2D u_source;
out vec4 frag_color;

vec4 readBlur(vec2 p) {
  vec2 pos=(p*u_size.zw+vec2(2.+u_offset,2.+u_blur.z))/u_blur.xy;
  vec4 a=texture(u_source,pos);
  vec4 b=texture(u_source,pos+vec2(0.,u_blur.w/u_blur.y));
  return mix(a,b,u_t.x);
}

void main() {
  vec2 p=FlutterFragCoord().xy*u_size.xy;
  if(u_t.y>.5) {frag_color=readBlur(p);return;}
  vec2 v=p-u_origin.xy;
  vec2 axis=u_origin.zw;
  vec2 q=vec2(dot(v,axis),dot(v,vec2(-axis.y,axis.x)));
  // The zero set is a Cassini oval. A first-order signed distance
  // estimate gives one continuous rim as the two components join.
  float a2=u_curve.x;
  float root=sqrt(4.*a2*q.x*q.x+u_curve.y);
  vec2 g=vec2(q.x*(1.-2.*a2/root),q.y);
  float inv=inversesqrt(max(1.e-5,dot(g,g)));
  float sdf=(dot(q,q)+a2-root)*.5*inv;
  float aa=.6*u_curve.z;
  if(sdf>1.8+aa){frag_color=vec4(0.);return;}
  float interior=1.-smoothstep(-aa,aa,sdf);
  vec2 normal=mat2(axis.x,axis.y,-axis.y,axis.x)*(g*inv);
  float glint=smoothstep(.90,.95,abs(dot(normal,vec2(.65,.76))));
  float edge=abs(sdf);
  vec4 value=vec4(0.);
  if(u_curve.w>.5)value=readBlur(p);
  float t=clamp(dot(p,vec2(960.,540.))/(960.*960.+540.*540.),0.,1.);
  vec4 tint=mix(vec4(.482,.875,1.,.196),vec4(1.,.949,.98,.094),min(1.,t*2.));
  tint=mix(tint,vec4(.604,.671,1.,.271),max(0.,2.*t-1.));
  value=(vec4(tint.rgb,1.)*tint.a+value*(1.-tint.a))*interior;
  float a=.341*(1.-smoothstep(1.8-aa,1.8+aa,edge));
  value=mix(value,vec4(.016,.09,.255,1.),a);
  a=.624*(1.-smoothstep(.65-aa,.65+aa,edge));
  value=mix(value,vec4(.808,.984,1.,1.),a);
  a=glint*(1.-smoothstep(.55-aa,.55+aa,edge));
  frag_color=mix(value,vec4(1.),a);
}
