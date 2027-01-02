#include <flutter/runtime_effect.glsl>

// Reconstruct on tile corners. Each pair at opposite offsets sees
// opposite parities, including both halves of the bilinear footprint.
uniform vec2 u_gridSize;
uniform vec3 u_o;
uniform vec3 u_w;
uniform float u_origin;
uniform sampler2D u_grid;
out vec4 frag_color;
void main() {
  vec2 u_inv = 1. / u_gridSize;
  vec2 uv = (floor(FlutterFragCoord().xy) + u_origin) * u_inv;
  vec4 total = vec4(0.);
  for (int j = 0; j < 3; ++j) {
    for (int i = 0; i < 3; ++i) {
      vec2 d = vec2(u_o[i], u_o[j]) * u_inv;
      vec2 e = vec2(d.x, -d.y);
      total += (texture(u_grid, uv + d) + texture(u_grid, uv - d) +
                texture(u_grid, uv + e) + texture(u_grid, uv - e)) *
               (u_w[i] * u_w[j]);
    }
  }
  frag_color = total;
}
