#include <flutter/runtime_effect.glsl>

// 32 bilinear lookups. Each of the sixteen paired rows and columns
// sees two symmetric locations. Phase cycles over 4 x 2 adjacent cells.
uniform vec2 u_size;
uniform vec2 u_view;
uniform vec2 u_origin;
uniform sampler2D u_src;
out vec4 frag_color;
vec4 pointAt(vec2 p){
  return texture(u_src,(clamp(p,vec2(.5),u_view-.5)+u_origin)/u_size);
}
void main(){
  vec2 tile=floor(FlutterFragCoord().xy)-2.;
  vec2 origin=tile*32.;
  float phase=mod(tile.x,4.)+4.*mod(tile.y,2.);
  vec4 sum=vec4(0.);
  for(int i=0;i<8;i++){
    float y=float(i);
    float x=mod(3.*y+phase,8.);
    vec2 p=vec2(x,y)*2.+1.;
    sum+=pointAt(origin+p);
    sum+=pointAt(origin+vec2(32.-p.x,p.y));
    sum+=pointAt(origin+vec2(p.x,32.-p.y));
    sum+=pointAt(origin+32.-p);
  }
  frag_color=sum*(1./32.);
}
