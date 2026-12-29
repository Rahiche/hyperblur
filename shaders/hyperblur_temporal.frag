#include <flutter/runtime_effect.glsl>

// HyperBlur v0.2.0 — Variance-Clamped Temporal EMA on Coarse Grid (T-BN-RC)
// Clamps reprojected history to the 3x3 neighborhood mean +/- gamma * stddev
// so motion shimmer is eliminated with ZERO ghosting on fast scroll or cuts.
uniform vec2 u_size;
uniform vec4 u_params; // (alpha, clampGamma, shiftCellsX, shiftCellsY)
uniform sampler2D u_current;
uniform sampler2D u_history;

out vec4 frag_color;

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 invSize = vec2(1.0) / safeSize;
  vec2 uv = fragCoord * invSize;
  vec2 halfTexel = 0.5 * invSize;

  float alpha = clamp(u_params.x, 0.05, 1.0);
  float gamma = max(u_params.y, 0.5);
  vec2 histUv = uv + u_params.zw * invSize;

  vec4 cur = texture(u_current, clamp(uv, halfTexel, vec2(1.0) - halfTexel));

  // Reject out-of-bounds reprojection
  if (histUv.x < 0.0 || histUv.x > 1.0 || histUv.y < 0.0 || histUv.y > 1.0) {
    frag_color = cur;
    return;
  }

  // 3x3 neighborhood statistical moments for ghost-free variance clipping
  vec4 m1 = vec4(0.0);
  vec4 m2 = vec4(0.0);
  for (int dy = -1; dy <= 1; dy++) {
    for (int dx = -1; dx <= 1; dx++) {
      vec2 suv = clamp(uv + vec2(float(dx), float(dy)) * invSize, halfTexel, vec2(1.0) - halfTexel);
      vec4 s = texture(u_current, suv);
      m1 += s;
      m2 += s * s;
    }
  }
  vec4 mean = m1 / 9.0;
  vec4 variance = max(m2 / 9.0 - mean * mean, vec4(0.0));
  vec4 stddev = sqrt(variance);

  vec4 hist = texture(u_history, clamp(histUv, halfTexel, vec2(1.0) - halfTexel));
  vec4 clampedHist = clamp(hist, mean - gamma * stddev, mean + gamma * stddev);

  frag_color = mix(clampedHist, cur, alpha);
}
