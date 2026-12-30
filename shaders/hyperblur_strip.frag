#include <flutter/runtime_effect.glsl>

// Index from the viewport, including the two replicated guard bins.
// A 2x2 sample may straddle two images. Each row handles only its half.
uniform vec2 u_size;
uniform float u_top;
uniform float u_height;
uniform float u_dense;
uniform sampler2D u_src;
out vec4 frag_color;
void main(){
  vec2 p=floor(FlutterFragCoord().xy);
  float y=clamp(p.y-64.,0.,u_height-1.)-u_top+.5;
  float cell=p.x-2.;
  float x=32.*cell+1.;
  if(u_dense>.5){
    vec4 sum=vec4(0.);
    for(int i=0;i<16;i++)
      sum+=texture(u_src,vec2(x+2.*float(i),y)/u_size);
    frag_color=sum*(1./16.);
  }else{
    float phase=mod(cell,4.)+4.*mod(floor(p.y/32.),2.);
    float j=mod(floor(p.y*.5),16.);
    float dx=2.*mod(3.*min(j,15.-j)+phase,8.);
    frag_color=.5*(texture(u_src,vec2(x+dx,y)/u_size)
                   +texture(u_src,vec2(x+30.-dx,y)/u_size));
  }
}
