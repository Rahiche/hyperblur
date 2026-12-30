#include <flutter/runtime_effect.glsl>
uniform vec2 u_extent;
uniform float u_time;
uniform float u_mode;
out vec4 frag_color;
void main(){
  vec2 i=floor(FlutterFragCoord().xy);
  vec2 p=i*32./u_extent;
  float t=u_time*.78539816;
  float d=length((p-vec2(.5+.3*sin(t),.5+.32*cos(2.*t)))*vec2(1.65,1.));
  float m=smoothstep(-.52,.52,cos(13.*d-3.*t)+.45*sin(11.*p.y+2.*t));
  if(u_mode>.5) m=.5+.5*cos(4.*t)*(1.-2.*mod(i.x,2.));
  if(u_mode>1.5) m=step(.5,fract(sin(dot(i+floor(u_time*8.),vec2(12.9898,78.233)))*437.54));
  frag_color=vec4(vec3(m),1.);
}
