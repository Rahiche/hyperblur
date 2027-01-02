#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform float u_mips;
uniform sampler2D u_base;
uniform sampler2D u_pyramid;
out vec4 frag_color;

// Non-overlapping 2x2 footprints. Clamp the *source* before averaging,
// including the partial last tile and the six-tile halo.
vec4 full(vec2 origin, vec2 inv) {
  vec4 total = vec4(0.);
  for (int y = 0; y < 16; ++y) {
    vec4 row = vec4(0.);
    for (int x = 0; x < 16; ++x) {
      row += texture(u_base, (origin+1.+2.*vec2(float(x),float(y))) * inv);
    }
    total += row;
  }
  return total / 256.;
}
vec4 tile8(vec2 c,vec2 inv) {
  vec2 r = vec2(8.,-8.);
  return .25*(texture(u_pyramid,(c-8.)*inv)+texture(u_pyramid,(c+8.)*inv)+
              texture(u_pyramid,(c-r)*inv)+texture(u_pyramid,(c+r)*inv));
}
void main() {
  vec2 cell = floor(FlutterFragCoord().xy) - 6.;
  vec2 inv = 1./u_size;
  vec2 origin = 32.*cell;
  vec2 center = origin+16.;
  vec4 mip = vec4(0.);
  if(u_mips > 2.5) {
    vec2 lane = mod(cell,2.);
    vec2 p = center - 24.*lane;
    vec4 a = tile8(p,inv);
    vec4 b = tile8(p+vec2(24.,0.),inv);
    vec4 c = tile8(p+vec2(0.,24.),inv);
    vec4 d = tile8(p+24.,inv);
    mip = mix(mix(a,b,lane.x),mix(c,d,lane.x),lane.y);
  } else if(u_mips > 1.5) {
    // One bilinear read at a junction of four 16x16 averages covers
    // a 32x32 tile. Use four affine offsets, then choose by lane.
    vec2 lane = mod(cell,2.);
    vec2 p = center - 16.*lane;
    vec4 a = texture(u_pyramid,p*inv);
    vec4 b = texture(u_pyramid,(p+vec2(16.,0.))*inv);
    vec4 c = texture(u_pyramid,(p+vec2(0.,16.))*inv);
    vec4 d = texture(u_pyramid,(p+16.)*inv);
    mip = mix(mix(a,b,lane.x),mix(c,d,lane.x),lane.y);
  } else if(u_mips > .5) {
    mip = texture(u_pyramid, center * inv);
  }
  bvec2 outside = bvec2(origin.x<0. || origin.x>=u_size.x,
                        origin.y<0. || origin.y>=u_size.y);
  if (outside.x && outside.y) {
    frag_color = texture(u_base, center * inv);
  } else if (outside.x || outside.y) {
    vec2 axis = outside.x ? vec2(0.,1.) : vec2(1.,0.);
    vec4 sum = vec4(0.);
    for(int i=0;i<16;++i){
      sum += texture(u_base,(center + (2.*float(i)-15.)*axis)*inv);
    }
    frag_color = sum/16.;
  } else if (u_mips > .5 && all(lessThanEqual(origin+32.,u_size))) {
    frag_color = mip;
  } else {
    frag_color = full(origin, inv);
  }
}
