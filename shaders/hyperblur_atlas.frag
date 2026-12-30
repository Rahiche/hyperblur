#include <flutter/runtime_effect.glsl>

// One invocation per output texel. Each band selects a fixed 23-tap
// symmetric kernel. Horizontal filtering broadcasts one input to all bands.
// Vertical filtering clamps within the matching horizontal band.
uniform vec2 u_input; // engine supplies the full packed input in filter mode
uniform vec2 u_config; // level count, 0 horizontal / 1 vertical / 2 image filter
uniform vec4 u_a0;
uniform vec4 u_b0;
uniform vec4 u_c0;
uniform vec4 u_a1;
uniform vec4 u_b1;
uniform vec4 u_c1;
uniform vec4 u_a2;
uniform vec4 u_b2;
uniform vec4 u_c2;
uniform vec4 u_a3;
uniform vec4 u_b3;
uniform vec4 u_c3;
uniform vec4 u_a4;
uniform vec4 u_b4;
uniform vec4 u_c4;
uniform vec4 u_a5;
uniform vec4 u_b5;
uniform vec4 u_c5;
uniform vec4 u_a6;
uniform vec4 u_b6;
uniform vec4 u_c6;
uniform vec4 u_a7;
uniform vec4 u_b7;
uniform vec4 u_c7;

uniform sampler2D u_source;
out vec4 frag_color;

vec4 pairAt(vec2 xy,vec2 axis,float stepSize,vec2 hi,vec2 origin,vec2 inv) {
  vec2 d=axis*stepSize;
  return texture(u_source,(min(xy+d,hi)+origin)*inv)
        +texture(u_source,(max(xy-d,vec2(0.5))+origin)*inv);
}

void main() {
  bool joined=u_config.y>1.5;
  vec4 u_layout=vec4(u_input.x,joined ? u_input.y/u_config.x : u_input.y,
                     u_config.x,min(1.,u_config.y));
  vec2 xy=floor(FlutterFragCoord().xy)+0.5;
  float k=floor(xy.y/u_layout.y);
  xy.y-=k*u_layout.y;
  vec4 a=u_a0, b=u_b0, c=u_c0;
  if (k==1.0) { a=u_a1; b=u_b1; c=u_c1; }
  else if (k==2.0) { a=u_a2; b=u_b2; c=u_c2; }
  else if (k==3.0) { a=u_a3; b=u_b3; c=u_c3; }
  else if (k==4.0) { a=u_a4; b=u_b4; c=u_c4; }
  else if (k==5.0) { a=u_a5; b=u_b5; c=u_c5; }
  else if (k==6.0) { a=u_a6; b=u_b6; c=u_c6; }
  else if (k==7.0) { a=u_a7; b=u_b7; c=u_c7; }

  vec2 axis=vec2(1.0-u_layout.w,u_layout.w);
  vec2 origin=vec2(0.0,k*u_layout.y*u_layout.w);
  // Both stages render into offscreen pictures. Keep the same band order
  // in the image filter as in the explicitly bound sampler.
  vec2 inv=1.0/(u_layout.xy*vec2(1.0,mix(1.0,u_layout.z,u_layout.w)));
  vec2 hi=u_layout.xy-0.5;
  vec4 sum=a.x*texture(u_source,(xy+origin)*inv);
  sum+=a.y*pairAt(xy,axis,1.0,hi,origin,inv);
  sum+=a.z*pairAt(xy,axis,2.0,hi,origin,inv);
  sum+=a.w*pairAt(xy,axis,3.0,hi,origin,inv);
  sum+=b.x*pairAt(xy,axis,4.0,hi,origin,inv);
  sum+=b.y*pairAt(xy,axis,5.0,hi,origin,inv);
  sum+=b.z*pairAt(xy,axis,6.0,hi,origin,inv);
  sum+=b.w*pairAt(xy,axis,7.0,hi,origin,inv);
  sum+=c.x*pairAt(xy,axis,8.0,hi,origin,inv);
  sum+=c.y*pairAt(xy,axis,9.0,hi,origin,inv);
  sum+=c.z*pairAt(xy,axis,10.0,hi,origin,inv);
  sum+=c.w*pairAt(xy,axis,11.0,hi,origin,inv);
  frag_color=sum;
}
