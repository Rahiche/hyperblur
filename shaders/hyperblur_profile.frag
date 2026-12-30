#include <flutter/runtime_effect.glsl>

// One component per row per horizontal bin, then the orthogonal pass
// after stitching the profiles. The texture sampler clamps at the viewport.
uniform vec2 u_size;
uniform float u_vertical;
uniform sampler2D u_src;
out vec4 frag_color;
void main(){
  float vertical=min(1.,u_vertical);
  vec2 axis=vec2(1.-vertical,vertical);
  vec2 p=floor(FlutterFragCoord().xy);
  vec2 origin=mix(p+.5,(p-2.)*32.+1.,axis);
  if(u_vertical>1.5)origin.y+=64.;
  vec4 sum=vec4(0.);
  for(int i=0;i<16;i++)
    sum+=texture(u_src,(origin+axis*(2.*float(i)))/u_size);
  frag_color=sum*(1./16.);
}
