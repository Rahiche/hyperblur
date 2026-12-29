#include <flutter/runtime_effect.glsl>

// Normalized symmetric coefficients supplied by HyperBlurMath. Zero padding
// permits a fixed upper bound without dynamically indexing vectors in SkSL.
uniform vec2 u_size;
uniform vec2 u_axis;
uniform vec4 u_w0;
uniform vec4 u_w1;
uniform vec4 u_w2;
uniform sampler2D u_texture;
out vec4 frag_color;

float weight(int i) {
  if (i == 1) return u_w0.y;
  if (i == 2) return u_w0.z;
  if (i == 3) return u_w0.w;
  if (i == 4) return u_w1.x;
  if (i == 5) return u_w1.y;
  if (i == 6) return u_w1.z;
  if (i == 7) return u_w1.w;
  if (i == 8) return u_w2.x;
  if (i == 9) return u_w2.y;
  if (i == 10) return u_w2.z;
  return u_w2.w;
}

void main() {
  vec2 uv = (floor(FlutterFragCoord().xy) + 0.5) / u_size;
  vec2 lo = 0.5 / u_size;
  vec2 hi = vec2(1.0) - lo;
  vec2 axis = u_axis / u_size;
  vec4 sum = u_w0.x * texture(u_texture, uv);
  for (int i = 1; i <= 11; ++i) {
    float w = weight(i);
    if (w == 0.0) break;
    vec2 offset = float(i) * axis;
    sum += w * (texture(u_texture, clamp(uv + offset, lo, hi)) +
                texture(u_texture, clamp(uv - offset, lo, hi)));
  }
  frag_color = sum;
}
