#include <flutter/runtime_effect.glsl>

// Source is the last exact grid of 8x8 means. The guarded destination
// uses 32x32 cells. Only full tiles inside the retained region are drawn.
uniform vec2 u_size;
uniform vec2 u_shift; // anchor displacement in whole 8-pixel cells (floor)
uniform vec2 u_axis;
uniform float u_fraction;
uniform float u_midpoint;
uniform sampler2D u_history;
out vec4 frag_color;

vec4 part(vec4 mean) {
  if (u_midpoint < .5) return u_fraction * mean;
  // The selected strip and its complement both have samples in [0,1].
  return .5 * (min(mean, vec4(u_fraction)) +
               max(vec4(0.), mean - (1. - u_fraction)));
}
void main() {
  vec2 a = floor(FlutterFragCoord().xy) * 4. + u_shift + .5;
  vec2 dir = u_axis, crossDir = dir.yx;
  vec2 inv = 1. / u_size;
  vec4 sum = vec4(0.);
  for (int i=0; i<4; i++) {
    vec2 p = a + float(i) * crossDir;
    vec4 left = texture(u_history, p * inv);
    vec4 right = texture(u_history, (p + 4. * dir) * inv);
    sum += left - part(left) + part(right);
    sum += texture(u_history, (p + dir) * inv)
         + texture(u_history, (p + 2. * dir) * inv)
         + texture(u_history, (p + 3. * dir) * inv);
  }
  frag_color = sum * .0625;
}
