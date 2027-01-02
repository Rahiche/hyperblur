#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform float u_kind;
uniform float u_shift;
out vec4 frag_color;
void main() {
  vec2 p = floor(FlutterFragCoord().xy);
  if (u_kind < .5) {
    frag_color = vec4(vec3(step(u_size.x * .5, p.x)), 1.);
    return;
  }
  p.x += u_shift;
  float comb = 1.-step(1., mod(p.x,32.));
  float check = mod(floor(p.x/3.) + floor(p.y/5.),2.);
  float diag = 1.-step(7.,mod(3.*p.x+5.*p.y,37.));
  frag_color = vec4(comb,check,diag,1.);
}
