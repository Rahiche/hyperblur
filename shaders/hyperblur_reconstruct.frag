#include <flutter/runtime_effect.glsl>

// Cubic reconstruction with sixteen samples at texel centers.
// Uniform layout:
//   u_size       : (cardWidth, cardHeight)
//   u_coarseSize : (coarseW, coarseH)
//   u_uvRect     : (uvOriginX, uvOriginY, uvSpanX, uvSpanY) already multiplied by uvScale
//   u_tint       : (r, g, b, tintAmount)
//   u_glass      : (specularStrength, saturationBoost, linearEncode, dither)
uniform vec2 u_size;
uniform vec2 u_coarseSize;
uniform vec4 u_uvRect;
uniform vec4 u_tint;
uniform vec4 u_glass;
uniform vec2 u_cross; // rotated or skewed card axes
uniform float u_cached; // -1 fit knots, 0 cubic, 1 bilinear
uniform sampler2D u_coarseTex;

out vec4 frag_color;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec4 bsplineWeights(float f) {
  float f2 = f * f;
  float f3 = f2 * f;
  return (1.0 / 6.0) * vec4(
    -f3 + 3.0 * f2 - 3.0 * f + 1.0,
    3.0 * f3 - 6.0 * f2 + 4.0,
    -3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0,
    f3
  );
}

// A second derivative correction makes each 16-pixel ramp have the
// same mean as the cubic it replaces on the aligned scale-32 pixel grid.
vec4 knotWeights(float f) {
  const float c = 1.0 / 48.0 + 1.0 / (24.0 * 32.0 * 32.0);
  return bsplineWeights(f) - c * vec4(1.0-f, 3.0*f-2.0, 1.0-3.0*f, f);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 localUv = fragCoord / safeSize;

  // Map card-local UV into exact physical coarse texel coordinates (ceil(H/S) fix)
  vec2 scopeUv = u_uvRect.xy + localUv * u_uvRect.zw + localUv.yx * u_cross;
  vec2 coarseSz = max(u_coarseSize, vec2(1.0));
  vec2 invCoarse = vec2(1.0) / coarseSz;
  vec2 texPos = scopeUv * coarseSz - vec2(0.5);
  if (u_cached < -0.5) texPos = (fragCoord-0.5)*0.5-0.5;
  vec2 baseIdx = floor(texPos);
  vec2 frac = texPos - baseIdx;

  vec2 minUv = 0.5 * invCoarse;
  vec2 maxUv = vec2(1.0) - minUv;
  vec4 col = vec4(0.0);
  if (u_cached > 0.5) {
    // Explicit bilinear interpolation also works with nearest-only samplers.
    vec2 lo = clamp((baseIdx+0.5)*invCoarse, minUv, maxUv);
    vec2 hi = clamp((baseIdx+1.5)*invCoarse, minUv, maxUv);
    col = mix(mix(texture(u_coarseTex, lo), texture(u_coarseTex, vec2(hi.x,lo.y)), frac.x),
              mix(texture(u_coarseTex, vec2(lo.x,hi.y)), texture(u_coarseTex, hi), frac.x), frac.y);
  } else {
    vec4 wx = u_cached < -0.5 ? knotWeights(frac.x) : bsplineWeights(frac.x);
    vec4 wy = u_cached < -0.5 ? knotWeights(frac.y) : bsplineWeights(frac.y);
    for (int dy = 0; dy < 4; dy++) {
      float wyv = dy == 0 ? wy.x : (dy == 1 ? wy.y : (dy == 2 ? wy.z : wy.w));
      float yCoord = clamp((baseIdx.y + float(dy) - 0.5) * invCoarse.y, minUv.y, maxUv.y);
      vec4 rowAcc = vec4(0.0);
      for (int dx = 0; dx < 4; dx++) {
        float wxv = dx == 0 ? wx.x : (dx == 1 ? wx.y : (dx == 2 ? wx.z : wx.w));
        float xCoord = clamp((baseIdx.x + float(dx) - 0.5) * invCoarse.x, minUv.x, maxUv.x);
        rowAcc += texture(u_coarseTex, vec2(xCoord, yCoord)) * wxv;
      }
      col += rowAcc * wyv;
    }
  }

  // Unpremultiply safely before linear encode & Liquid Glass grading
  float alpha = clamp(col.a, 0.0, 1.0);
  vec3 rgb = alpha > 1e-4 ? clamp(col.rgb / alpha, 0.0, 1.0) : vec3(0.0);

  if (u_glass.z > 0.5) {
    rgb = mix(rgb * 12.92, 1.055 * pow(rgb, vec3(1.0 / 2.4)) - 0.055,
              step(vec3(0.0031308), rgb));
  }

  float sat = u_glass.y;
  if (abs(sat) > 0.001) {
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    rgb = mix(vec3(luma), rgb, 1.0 + sat);
  }

  float tintAmt = clamp(u_tint.a, 0.0, 1.0);
  if (tintAmt > 0.001) {
    rgb = mix(rgb, u_tint.rgb, tintAmt);
  }

  float specAmt = clamp(u_glass.x, 0.0, 1.0);
  if (specAmt > 0.001) {
    float spec = pow(clamp(1.0 - localUv.y, 0.0, 1.0), 4.0) * specAmt * 0.16;
    rgb += vec3(spec);
  }

  if (u_glass.w > 0.5) {
    float n1 = ign(fragCoord);
    float n2 = ign(fragCoord + vec2(19.0, 37.0));
    // Ultra-fine triangular debanding (+/-0.35 LSB)
    rgb += vec3((n1 + n2 - 1.0) * (0.35 / 255.0));
  }

  rgb = clamp(rgb, 0.0, 1.0);
  frag_color = vec4(rgb * alpha, alpha);
}
