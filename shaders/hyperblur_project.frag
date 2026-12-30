#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform sampler2D u_stats;
uniform sampler2D u_mask;
out vec4 frag_color;
void main(){
  vec2 p=floor(FlutterFragCoord().xy);
  vec2 cells=ceil(u_size/32.);
  vec2 tile=p-2., base=clamp(tile,vec2(0.),cells-1.);
  vec2 norm=1.+step(vec2(0.),tile)*step(32.*(tile+1.),u_size);
  vec2 dim=(cells+4.)*vec2(5.,1.);
  vec3 color=texture(u_stats,(p+.5)/dim).rgb;
  vec3 delta=vec3(0.);
  for(int i=0;i<4;i++){
    vec2 corner=vec2(mod(float(i),2.),floor(float(i)*.5));
    float m=texture(u_mask,(base+corner+.5)/(cells+1.)).r;
    vec2 uv=(p+.5)/dim+vec2((float(i)+1.)*.2,0.);
    delta+=(m-.5)*(2.*texture(u_stats,uv).rgb-1.);
  }
  frag_color=vec4(clamp(color+delta/(norm.x*norm.y),0.,1.),1.);
}
