#include <flutter/runtime_effect.glsl>

// Reconstruct on tile corners. Each pair at opposite offsets sees
// opposite parities, including both halves of the bilinear footprint.
uniform vec2 u_inv;
uniform vec3 u_o;
uniform vec3 u_w;
uniform sampler2D u_grid;
out vec4 frag_color;

vec4 quartet(vec2 uv, vec2 offset) {
  vec2 d = offset * u_inv;
  vec2 e = vec2(d.x, -d.y);
  return texture(u_grid, uv + d) + texture(u_grid, uv - d) +
         texture(u_grid, uv + e) + texture(u_grid, uv - e);
}

void main() {
  vec2 uv = (floor(FlutterFragCoord().xy) + 6.) * u_inv;
  float a = u_w.x, b = u_w.y, c = u_w.z;
  // Move the three missing outer products inward, preserving every
  // row and column sum of the 3x3 quadrant. a + b + c = 1/2.
  frag_color = (a*a - c*(b+c)) * quartet(uv, u_o.xx)
             + a*b * (quartet(uv, u_o.xy) + quartet(uv, u_o.yx))
             + b*(b+c) * quartet(uv, u_o.yy)
             + .5*c * (quartet(uv, u_o.xz) + quartet(uv, u_o.zx));
}
