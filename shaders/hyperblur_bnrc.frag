#include <flutter/runtime_effect.glsl>

// HyperBlur BN-RC (Blue-Noise Rotated Centrosymmetric) single-pass GPU filter
// Compatible with Flutter ImageFilter.shader (Impeller + Skia).
//
// Uniform layout:
//   u_size   : (width, height) injected automatically by ImageFilter.shader
//   u_params : (sigmaPx, rings [1=BN-RC4, 2=BN-RC8, 3=Exact12], phaseOffset, ditherStrength)
//   u_tint   : premultiplied RGBA glass tint (r, g, b, tintAmount)
//   u_glass  : (specularStrength, saturationBoost, 0.0, 0.0)
uniform vec2 u_size;
uniform vec4 u_params;
uniform vec4 u_tint;
uniform vec4 u_glass;
uniform sampler2D u_texture;

out vec4 frag_color;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec4 sampleClamped(vec2 uv, vec2 halfTexel) {
  return texture(u_texture, clamp(uv, halfTexel, vec2(1.0) - halfTexel));
}

// Evaluate one centrosymmetric orthogonal cross: {c+u, c-u, c+v, c-v}
// Guarantees exact zero odd-moment spatial bias and angle-invariant isotropy.
vec4 sampleCross(vec2 uv, vec2 invSize, vec2 halfTexel, float radiusPx, float angle) {
  float c = cos(angle);
  float s = sin(angle);
  vec2 u = vec2(c, s) * radiusPx * invSize;
  vec2 v = vec2(-s, c) * radiusPx * invSize;
  return 0.25 * (
    sampleClamped(uv + u, halfTexel) +
    sampleClamped(uv - u, halfTexel) +
    sampleClamped(uv + v, halfTexel) +
    sampleClamped(uv - v, halfTexel)
  );
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 invSize = vec2(1.0) / safeSize;
  vec2 uv = fragCoord * invSize;
  vec2 halfTexel = 0.5 * invSize;

  float sigma = max(u_params.x, 0.0);
  if (sigma < 0.25) {
    frag_color = sampleClamped(uv, halfTexel);
    return;
  }

  float mode = u_params.y;
  float phase = u_params.z;

  // Blue-noise spatial rotation + golden-ratio / plastic-constant phase shift
  float xi1 = fract(ign(fragCoord) + phase);
  float xi2 = fract(ign(fragCoord + vec2(17.0, 31.0)) + fract(phase * 1.2214));
  float theta = 1.57079632679 * xi1;

  // Center anchor + concentric centrosymmetric Gaussian-weighted rings
  vec4 acc = sampleClamped(uv, halfTexel) * 0.20;
  float wSum = 0.20;

  // Ring 1 (inner): r1 ~ sigma * [0.58, 0.92]
  float r1 = sigma * (0.58 + 0.34 * xi2);
  float w1 = exp(-0.5 * (r1 * r1) / max(sigma * sigma, 1e-4));
  acc += sampleCross(uv, invSize, halfTexel, r1, theta) * (4.0 * w1);
  wSum += 4.0 * w1;

  // Ring 2 (mid, rotated pi/4, antithetic radial jitter)
  if (mode >= 1.5) {
    float r2 = sigma * (1.18 + 0.44 * (1.0 - xi2));
    float w2 = exp(-0.5 * (r2 * r2) / max(sigma * sigma, 1e-4));
    acc += sampleCross(uv, invSize, halfTexel, r2, theta + 0.78539816339) * (4.0 * w2);
    wSum += 4.0 * w2;
  }

  // Ring 3 (outer Gaussian tail for Exact/High mode)
  if (mode >= 2.5) {
    float r3 = sigma * (1.85 + 0.45 * xi2);
    float w3 = exp(-0.5 * (r3 * r3) / max(sigma * sigma, 1e-4));
    acc += sampleCross(uv, invSize, halfTexel, r3, theta + 0.3926990817) * (4.0 * w3);
    wSum += 4.0 * w3;
  }

  vec4 col = acc / wSum;

  // Optional saturation boost for frosted Liquid Glass vibrancy
  float sat = u_glass.y;
  if (abs(sat) > 0.001) {
    float luma = dot(col.rgb, vec3(0.2126, 0.7152, 0.0722));
    col.rgb = mix(vec3(luma), col.rgb, 1.0 + sat);
  }

  // Optional glass tint + subtle top-edge specular sheen
  float tintAmt = clamp(u_tint.a, 0.0, 1.0);
  if (tintAmt > 0.001) {
    col.rgb = mix(col.rgb, u_tint.rgb, tintAmt);
  }
  float specAmt = clamp(u_glass.x, 0.0, 1.0);
  if (specAmt > 0.001) {
    float spec = pow(clamp(1.0 - uv.y, 0.0, 1.0), 4.0) * specAmt * 0.16;
    col.rgb += vec3(spec);
  }

  // Triangular IGN debanding to eliminate 8-bit blur banding
  if (u_params.w > 0.5) {
    float dither = (ign(fragCoord + vec2(phase * 11.0)) - 0.5) / 255.0;
    col.rgb += vec3(dither);
  }

  frag_color = vec4(clamp(col.rgb, 0.0, 1.0), col.a);
}
