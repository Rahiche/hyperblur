#include <flutter/runtime_effect.glsl>

// Variance-conserving 2D residual Gaussian pass on the coarse grid.
// sigmaRes = sqrt(max(0.0, (sigma^2 / S^2) - 5/12 + 1/(12*S^2)))
uniform vec2 u_size;
uniform float u_sigmaRes;
uniform sampler2D u_texture;

out vec4 frag_color;

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 invSize = vec2(1.0) / safeSize;
  vec2 uv = fragCoord * invSize;
  vec2 halfTexel = 0.5 * invSize;

  float sr = max(u_sigmaRes, 0.05);
  float inv2s2 = 0.5 / (sr * sr);

  vec4 acc = vec4(0.0);
  float wSum = 0.0;

  // Compact 7x7 coarse residual kernel (covers +/-3 coarse texels = +/-96px at S=32)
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
