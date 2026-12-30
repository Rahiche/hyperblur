#include <flutter/runtime_effect.glsl>

// At each 8x8 cell exchange the same estimated partial sum across the
// shared boundary. Interior contributions cancel in the next 4x4 box.
uniform vec2 u_size;
uniform vec2 u_shift; // displacement in whole 8-pixel cells, rounded down
uniform vec2 u_axis;
uniform float u_fraction;
uniform sampler2D u_history;
out vec4 frag_color;

vec4 part(vec4 mean) {
  return .5 * (min(mean, vec4(u_fraction)) +
               max(vec4(0.), mean - (1. - u_fraction)));
}
void main() {
  vec2 p = floor(FlutterFragCoord().xy) + u_shift + .5;
  vec4 a = texture(u_history, p / u_size);
  vec4 b = texture(u_history, (p + u_axis) / u_size);
  frag_color = a - part(a) + part(b);
}
