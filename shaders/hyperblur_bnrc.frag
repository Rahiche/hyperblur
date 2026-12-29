#include <flutter/runtime_effect.glsl>

// Standalone Impeller filter. All offsets here are physical texels.
// Uniform layout (Flutter ImageFilter.shader):
//   u_size   : (width, height) injected automatically by Flutter
//   u_params : (sigmaPx, tier [1=fast, 2=balanced, 3=exact], dirX, dirY)
//   u_tint   : (r, g, b, tintAmount) — applied on final pass only
//   u_glass  : (specularStrength, saturationBoost, linearMode, ditherAndFinalPass)
//              linearMode: 0 = sRGB, 1 = decode->linear (pass 1), 2 = linear->encode (pass 2), 3 = both (single-pass)
uniform vec2 u_size;
uniform vec4 u_params;
uniform vec4 u_tint;
uniform vec4 u_glass;
uniform sampler2D u_texture;

out vec4 frag_color;

const float GOLDEN_ANGLE = 2.399963229728653;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec4 fetchPremul(vec2 uv, vec2 halfTexel, float decodeLinear) {
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  vec4 c = texture(u_texture, clamp(uv, halfTexel, vec2(1.0) - halfTexel));
  if (decodeLinear > 0.5) {
    // Decode the unpremultiplied sRGB sample.
    float a = max(c.a, 1e-4);
    vec3 straight = clamp(c.rgb / a, 0.0, 1.0);
    c.rgb = mix(straight / 12.92, pow((straight + 0.055) / 1.055, vec3(2.4)),
      step(vec3(0.04045), straight)) * c.a;
  }
  return c;
}

vec4 runSeparablePass(vec2 uv, vec2 invSize, vec2 halfTexel, float sigma, float tier, vec2 dir, float decodeLinear) {
  // Choose tap-pair count based on tier
  // Fast uses 5 offsets per side, balanced 8, exact 12.
  int pairs = tier >= 2.5 ? 12 : (tier >= 1.5 ? 8 : 5);

  // Span up to 2.85 * sigma
  float maxRadius = max(1.0, sigma * 2.85);
  float stepPx = max(1.0, maxRadius / float(pairs * 2));
  float inv2s2 = 0.5 / max(sigma * sigma, 1e-4);

  vec4 acc = fetchPremul(uv, halfTexel, decodeLinear);
  float wSum = 1.0;

  vec2 axis = dir * invSize;

  for (int i = 0; i < 12; i++) {
    if (i >= pairs) break;
    float d0 = (float(i) * 2.0 + 1.0) * stepPx;
    float d1 = (float(i) * 2.0 + 2.0) * stepPx;

    float w0 = exp(-d0 * d0 * inv2s2);
    float w1 = exp(-d1 * d1 * inv2s2);
    float wPair = w0 + w1;
    // Approximate a pair by its weighted position. Only adjacent linear taps combine exactly.
    float offset = (d0 * w0 + d1 * w1) / max(wPair, 1e-6);

    vec2 delta = axis * offset;
    acc += (fetchPremul(uv + delta, halfTexel, decodeLinear) +
            fetchPremul(uv - delta, halfTexel, decodeLinear)) * wPair;
    wSum += 2.0 * wPair;
  }

  return acc / max(wSum, 1e-5);
}

vec4 runDeterministicSmallGaussian(vec2 uv, vec2 invSize, vec2 halfTexel, float sigma, float decodeLinear) {
  // Deterministic 5x5 approximation for small radii (sigma <= 6px)
  float stepPx = max(1.0, (sigma * 2.4) / 2.0);
  float inv2s2 = 0.5 / max(sigma * sigma, 1e-4);
  vec4 acc = vec4(0.0);
  float wSum = 0.0;
  for (int dy = -2; dy <= 2; dy++) {
    float fy = float(dy) * stepPx;
    for (int dx = -2; dx <= 2; dx++) {
      float fx = float(dx) * stepPx;
      float w = exp(-(fx * fx + fy * fy) * inv2s2);
      acc += fetchPremul(uv + vec2(fx, fy) * invSize, halfTexel, decodeLinear) * w;
      wSum += w;
    }
  }
  return acc / max(wSum, 1e-5);
}

vec4 runImportanceVogelPass(vec2 fragCoord, vec2 uv, vec2 invSize, vec2 halfTexel, float sigma, float tier, float decodeLinear) {
  // Small radii (sigma <= 6px): deterministic 5x5 approximation.
  if (sigma <= 6.0) {
    return runDeterministicSmallGaussian(uv, invSize, halfTexel, sigma, decodeLinear);
  }

  // Importance-sampled 2D Gaussian Vogel disk (opt-in experimental single-pass mode)
  int count = tier >= 2.5 ? 28 : (tier >= 1.5 ? 20 : 12);
  float rot = 6.28318530718 * ign(fragCoord);

  vec4 acc = fetchPremul(uv, halfTexel, decodeLinear);
  float wSum = 1.0;

  for (int i = 0; i < 28; i++) {
    if (i >= count) break;
    float u = (float(i) + 0.5) / float(count);
    // Cap tail probability at 0.985 (~2.9 sigma) to avoid extreme outlier taps
    float r = sigma * sqrt(-2.0 * log(max(1.0 - u * 0.985, 0.015)));
    float theta = float(i) * GOLDEN_ANGLE + rot;
    vec2 delta = vec2(cos(theta), sin(theta)) * r * invSize;
    acc += fetchPremul(uv + delta, halfTexel, decodeLinear);
    wSum += 1.0;
  }

  return acc / max(wSum, 1e-5);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 invSize = vec2(1.0) / safeSize;
  vec2 uv = fragCoord * invSize;
  vec2 halfTexel = 0.5 * invSize;

  float sigma = max(u_params.x, 0.0);
  float linearMode = u_glass.z;
  float decodeLinear = (linearMode > 0.5 && linearMode < 1.5) || linearMode > 2.5 ? 1.0 : 0.0;
  float encodeLinear = (linearMode > 1.5) ? 1.0 : 0.0;
  float isFinalPass = u_glass.w;

  vec4 col;
  if (sigma < 0.25) {
    col = fetchPremul(uv, halfTexel, decodeLinear);
  } else {
    vec2 dir = u_params.zw;
    if (abs(dir.x) + abs(dir.y) > 0.5) {
      col = runSeparablePass(uv, invSize, halfTexel, sigma, u_params.y, dir, decodeLinear);
    } else {
      col = runImportanceVogelPass(fragCoord, uv, invSize, halfTexel, sigma, u_params.y, decodeLinear);
    }
  }

  // Unpremultiply safely before color grading / encoding
  float alpha = clamp(col.a, 0.0, 1.0);
  vec3 rgb = alpha > 1e-4 ? clamp(col.rgb / alpha, 0.0, 1.0) : vec3(0.0);

  if (encodeLinear > 0.5) {
    rgb = mix(rgb * 12.92, 1.055 * pow(rgb, vec3(1.0 / 2.4)) - 0.055,
      step(vec3(0.0031308), rgb));
  }

  if (isFinalPass >= 0.0) {
    // Optional vibrancy boost for Apple-style Liquid Glass
    float sat = u_glass.y;
    if (abs(sat) > 0.001) {
      float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
      rgb = mix(vec3(luma), rgb, 1.0 + sat);
    }

    // Optional frosted tint
    float tintAmt = clamp(u_tint.a, 0.0, 1.0);
    if (tintAmt > 0.001) {
      rgb = mix(rgb, u_tint.rgb, tintAmt);
    }

    // Optional top-edge specular sheen
    float specAmt = clamp(u_glass.x, 0.0, 1.0);
    if (specAmt > 0.001) {
      float spec = pow(clamp(1.0 - uv.y, 0.0, 1.0), 4.0) * specAmt * 0.16;
      rgb += vec3(spec);
    }

    // Triangular IGN debanding on 8-bit displays (when isFinalPass > 0.5)
    if (isFinalPass > 0.5) {
      float n1 = ign(fragCoord);
      float n2 = ign(fragCoord + vec2(19.0, 37.0));
      float dither = (n1 + n2 - 1.0) / 255.0;
      rgb += vec3(dither);
    }
  }

  rgb = clamp(rgb, 0.0, 1.0);
  frag_color = vec4(rgb * alpha, alpha);
}
