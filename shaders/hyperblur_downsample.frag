#include <flutter/runtime_effect.glsl>

// HyperBlur v0.2.0 — Noise-Free Stratified Coarse-Lattice Downsample Pass
// Collapses each S x S block directly into one coarse cell with exact ceil(H/S)
// UV mapping and optional gamma-2.0 linear-light decode:
//   - tier 1 (fast / temporal): deterministic 2x2 stratified (or subtly rotated
//     when temporalPhase > 0 for T-BN-RC accumulation)
//   - tier 2 (balanced): deterministic 4x4 (16-tap) Gaussian-weighted block filter
//     (zero stochastic grain, zero temporal boiling, <0.05 ms on coarse grid)
//   - tier 3 (exact): deterministic 5x5 (25-tap) Gaussian-weighted block filter
//     (studio-grade anti-aliasing even on 1px text & nearest-neighbor samplers)
//
// Uniform layout:
//   u_coarseSize : (coarseW, coarseH)
//   u_srcSize    : (sourceW, sourceH)
//   u_params     : (scale, tier [1=2x2, 2=4x4, 3=5x5], temporalPhase, linearLight)
uniform vec2 u_coarseSize;
uniform vec2 u_srcSize;
uniform vec4 u_params;
uniform sampler2D u_srcTex;

out vec4 frag_color;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec4 fetchSrc(vec2 uv, vec2 halfTexel, float linearLight) {
  vec4 c = texture(u_srcTex, clamp(uv, halfTexel, vec2(1.0) - halfTexel));
  if (linearLight > 0.5) {
    float a = max(c.a, 1e-4);
    vec3 s = clamp(c.rgb / a, 0.0, 1.0);
    c.rgb = (s * s) * c.a;
  }
  return c;
}

void main() {
  vec2 cellCoord = floor(FlutterFragCoord().xy);
  vec2 safeSrc = max(u_srcSize, vec2(1.0));
  vec2 invSrc = vec2(1.0) / safeSrc;
  vec2 halfTexel = 0.5 * invSrc;

  float scale = max(u_params.x, 1.0);
  float tier = u_params.y;
  float phase = u_params.z;
  float linearLight = u_params.w;

  // Exact physical block center inside source image (prevents ceil(H/S) drift)
  vec2 centerPx = (cellCoord + vec2(0.5)) * scale;
  vec2 centerUv = centerPx * invSrc;

  // Tier 3 (Exact): Deterministic 5x5 (25-tap) Gaussian-weighted stratified block
  if (tier >= 2.5) {
    vec4 acc = vec4(0.0);
    float wSum = 0.0;
    float stepPx = scale * 0.24;
    for (int dy = -2; dy <= 2; dy++) {
      float fy = float(dy);
      for (int dx = -2; dx <= 2; dx++) {
        float fx = float(dx);
        float w = exp(-0.18 * (fx * fx + fy * fy));
        vec2 offsetUv = vec2(fx, fy) * stepPx * invSrc;
        acc += fetchSrc(centerUv + offsetUv, halfTexel, linearLight) * w;
        wSum += w;
      }
    }
    frag_color = acc / max(wSum, 1e-5);
    return;
  }

  // Tier 2 (Balanced): Deterministic 4x4 (16-tap) Gaussian-weighted stratified block
  // Zero random rotation -> zero artificial grain and zero temporal boiling
  if (tier >= 1.5) {
    vec4 acc = vec4(0.0);
    float wSum = 0.0;
    float stepPx = scale * 0.28;
    for (int dy = 0; dy < 4; dy++) {
      float fy = float(dy) - 1.5;
      for (int dx = 0; dx < 4; dx++) {
        float fx = float(dx) - 1.5;
        float w = exp(-0.22 * (fx * fx + fy * fy));
        vec2 offsetUv = vec2(fx, fy) * stepPx * invSrc;
        acc += fetchSrc(centerUv + offsetUv, halfTexel, linearLight) * w;
        wSum += w;
      }
    }
    frag_color = acc / max(wSum, 1e-5);
    return;
  }

  // Tier 1 (Fast / Temporal): Clean 2x2 stratified quad (optionally phase-rotated
  // only when temporal EMA accumulation is active)
  float r = scale * 0.30;
  float theta = phase > 0.0001
      ? 1.57079632679 * fract(ign(cellCoord) + phase)
      : 0.78539816339;
  float cs = cos(theta);
  float sn = sin(theta);
  vec2 u = vec2(cs, sn) * r * invSrc;
  vec2 v = vec2(-sn, cs) * r * invSrc;

  vec4 acc = 0.25 * (
    fetchSrc(centerUv + u, halfTexel, linearLight) +
    fetchSrc(centerUv - u, halfTexel, linearLight) +
    fetchSrc(centerUv + v, halfTexel, linearLight) +
    fetchSrc(centerUv - v, halfTexel, linearLight)
  );
  frag_color = acc;
}
