#include <flutter/runtime_effect.glsl>

// Separable setup. Per axis, interior linear basis functions average
// exactly one half. Guards and partial cells need the full signed range.
uniform vec2 u_size;
uniform float u_vertical;
uniform sampler2D u_a;
uniform sampler2D u_b;
out vec4 frag_color;
void main(){
  vec2 p=floor(FlutterFragCoord().xy);
  vec2 cells=ceil(u_size/32.);
  float stride=cells.x+4.;
  float band=floor(p.x/stride);
  p.x-=band*stride;
  bool row=u_vertical<.5;
  float tile=(row?p.x:p.y)-2.;
  float n=row?u_size.x:u_size.y;
  float base=clamp(tile,0.,ceil(n/32.)-1.);
  float scale=(tile>=0. && (tile+1.)*32.<=n)?2.:1.;
  float side=row?band-1.:floor((band-1.)*.5);
  float column=band<.5?0.:1.+mod(band-1.,2.);
  vec3 total=vec3(0.);
  for(int i=0;i<32;i++){
    float pos=clamp(tile*32.+float(i)+.5,.5,n-.5);
    float f=pos/32.-base;
    float weight=scale*(side<.5?1.-f:f);
    if(row){
      vec2 uv=vec2(pos,p.y+.5)/u_size;
      vec3 a=texture(u_a,uv).rgb, b=texture(u_b,uv).rgb;
      total+=band<.5?.5*(a+b):weight*(b-a);
    }else{
      vec2 uv=vec2(column*stride+p.x+.5,pos)/vec2(3.*stride,n);
      vec3 v=texture(u_a,uv).rgb;
      total+=band<.5?v:weight*(2.*v-1.);
    }
  }
  vec3 outValue=band<.5?total/32.:.5+total/64.;
  frag_color=vec4(clamp(outValue,0.,1.),1.);
}
