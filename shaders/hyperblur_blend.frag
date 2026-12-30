#include <flutter/runtime_effect.glsl>

uniform vec2 u_size;
uniform float u_linear;
uniform sampler2D u_a;
uniform sampler2D u_b;
uniform sampler2D u_mask;
out vec4 frag_color;
void main(){
  vec2 p=FlutterFragCoord().xy;
  vec2 grid=ceil(u_size/32.)+1.;
  vec2 t=p/32.;
  float m;
  if(u_linear>.5){
    m=texture(u_mask,(t+.5)/grid).r;
  }else{
    vec2 b=floor(t)+.5, f=fract(t);
    m=mix(mix(texture(u_mask,b/grid).r,texture(u_mask,(b+vec2(1.,0.))/grid).r,f.x),
          mix(texture(u_mask,(b+vec2(0.,1.))/grid).r,texture(u_mask,(b+1.)/grid).r,f.x),f.y);
  }
  frag_color=mix(texture(u_a,p/u_size),texture(u_b,p/u_size),m);
}
