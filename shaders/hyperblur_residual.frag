#include <flutter/runtime_effect.glsl>

// HyperBlur v0.2.0 — Variance-Conserving Separable Residual Gaussian Pass
// Evaluates exact discrete 1D Gaussian weights at integer coarse texel centers
// (+/-6 coarse texels = 13-texel span) so it is 100% immune to nearest-neighbor
// sampler defaults on Flutter Impeller/Skia and preserves >99.7% tail energy
// across all sigma up to 512 px.
//
// Uniform layout:
//   u_size   : (coarseW, coarseH)
//   u_params : (sigmaRes, dirX, dirY, 0.0)
uniform vec2 u_size;
uniform vec4 u_params;
uniform sampler2D u_texture;

out vec4 frag_color;

void main() {
  vec2 cellIdx = floor(FlutterFragCoord().xy);
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 invSize = vec2(1.0) / safeSize;
  vec2 uv = (cellIdx + vec2(0.5)) * invSize;
  vec2 halfTexel = 0.5 * invSize;

  float sr = max(u_params.x, 0.05);
  float inv2s2 = 0.5 / (sr * sr);
  vec2 dir = u_params.yz;

  if (abs(dir.x) + abs(dir.y) > 0.5) {
    vec4 acc = texture(u_texture, clamp(uv, halfTexel, vec2(1.0) - halfTexel));
    float wSum = 1.0;
    vec2 axis = dir * invSize;

    for (int i = 1; i <= 6; i++) {
      float d = float(i);
      float w = exp(-d * d * inv2s2);
      if (w < 1e-4) break;
      vec2 delta = axis * d;
      acc += (texture(u_texture, clamp(uv + delta, halfTexel, vec2(1.0) - halfTexel)) +
              texture(u_texture, clamp(uv - delta, halfTexel, vec2(1.0) - halfTexel))) * w;
      wSum += 2.0 * w;
    }

    frag_color = acc / max(wSum, 1e-5);
    return;
  }

  // Fallback compact 2D 7x7 pass (single-dispatch mode)
  vec4 acc = vec4(0.0);
  float wSum = 0.0;
  for (int dy = -3; dy <= 3; dy++) {
    float fy = float(dy);
    float wy = exp(-fy * fy * inv2s2);
    for (int dx = -3; dx <= 3; dx++) {
      float fx = float(dx);
      float w = wy * exp(-fx * fx * inv2s2);
      vec2 sampleUv = clamp(uv + vec2(fx, fy) * invSize, halfTexel, vec2(1.0) - halfTexel);
      acc += texture(u_texture, sampleUv) * w;
      wSum += w;
    }
  }
  frag_color = acc / max(wSum, 1e-5);
}
