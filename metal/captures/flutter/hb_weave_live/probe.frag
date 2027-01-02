#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform float u_kind;
uniform float u_shift;
out vec4 frag_color;

// Generate the actual old sampling masks, with no source rescaling.
float laneValue(vec4 v,float i) {
  float k = mod(i,4.);
  return k < 1. ? v.x : k < 2. ? v.y : k < 3. ? v.z : v.w;
}

vec2 masks(vec2 p) {
  vec2 cell = floor(p / 32.);
  vec2 block = mod(floor(p * .5), 16.);
  vec2 bit = mod(cell, 2.);
  vec2 next = mod(floor(cell * .5), 2.);
  float high = mod(floor(cell.x * .25), 2.);
  vec3 shift = vec3(bit.x + next.x + high + next.y,
                    bit.x + bit.y + high + next.y, next.x + next.y);
  vec3 bits = vec3(1., 2., 4.);
  float i = floor(.5 * block.x);
  vec4 row = i < 4. ? vec4(0.,6.,4.,7.) : vec4(1.,5.,2.,3.);
  float j = dot(bits,mod(floor(laneValue(row,i)/bits) + shift, 2.));
  float x = 2.*i + mod(i + bit.y + step(2.,i)-step(4.,i),2.);
  float y = 2.*j + mod(j + bit.x + step(2.,j)-step(4.,j),2.);
  float weave = 1.-step(.5, length(block-vec2(x,y)));
  vec4 b = vec4(1.,2.,4.,8.);
  vec4 s = mod(floor((4.*mod(cell.x,4.)+mod(cell.y,4.))/b),2.);
  vec4 v = s.x*vec4(1.)+s.y*vec4(0.,1.,1.,0.)+
           s.z*vec4(1.,1.,0.,0.)+s.w*vec4(1.,0.,1.,1.);
  vec4 a = block.y<4.?vec4(6.,10.,1.,13.):block.y<8.?vec4(8.,2.,15.,5.):
           block.y<12.?vec4(3.,9.,4.,14.):vec4(11.,7.,12.,0.);
  float u = dot(b,mod(floor(laneValue(a,block.y)/b)+v,2.));
  return vec2(weave,1.-step(.5,abs(block.x-u)));
}
vec4 pattern(vec2 p, float shift) {
  if (u_kind < .5) {
    return vec4(vec3(step(u_size.x * .5, p.x)), 1.);
  }
  if (u_kind>3.5) {
    // Periods unrelated to the grid plus one-pixel checks.
    p.x += shift;
    return vec4(1.-step(1.,mod(p.x,31.)),
                      mod(p.x+p.y,2.),
                      1.-step(3.,mod(11.*p.x+7.*p.y,23.)),1.);
  }
  if (u_kind>1.5) {
    p += u_kind < 2.5 ? vec2(shift,0.) : vec2(0.,shift);
    return vec4(masks(p),1.-step(1.,mod(p.y,32.)),1.);
  }
  p.x += shift;
  float comb = 1.-step(1., mod(p.x,32.));
  float check = mod(floor(p.x/3.) + floor(p.y/5.),2.);
  float diag = 1.-step(7.,mod(3.*p.x+5.*p.y,37.));
  return vec4(comb,check,diag,1.);
}

void main() {
  vec2 p=floor(FlutterFragCoord().xy);
  if (u_kind>4.5) p=p.yx;
  float a=floor(u_shift);
  vec4 value=pattern(p,a);
  if (u_shift>a) value=mix(value,pattern(p,a+1.),u_shift-a);
  frag_color=value;
}
