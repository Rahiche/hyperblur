#include <flutter/runtime_effect.glsl>

// Sigg & Hadwiger 4-Tap Hardware Bilinear Cubic B-Spline Reconstruction
// Reconstructs a full-resolution C^2-continuous Gaussian surface directly
// from a tiny L2-resident coarse grid (ceil(W/S) x ceil(H/S)) with exact
// physical UV registration.
uniform vec2 u_size;
uniform vec2 u_coarseSize;
uniform vec2 u_uvScale;
uniform vec4 u_tint;
uniform vec4 u_glass;
uniform sampler2D u_coarseTex;

out vec4 frag_color;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(u_size, vec2(1.0));
  vec2 uv = fragCoord / safeSize;

  // Map full-res UV into exact physical coarse texel coordinates (ceil(H/S) fix)
  vec2 coarseSz = max(u_coarseSize, vec2(1.0));
  vec2 invCoarse = vec2(1.0) / coarseSz;
  vec2 texPos = (uv * u_uvScale) * coarseSz - vec2(0.5);
  vec2 i = floor(texPos);
  vec2 f = texPos - i;
  vec2 f2 = f * f;
  vec2 f3 = f2 * f;

  vec2 w0 = (1.0 / 6.0) * (-f3 + 3.0 * f2 - 3.0 * f + vec2(1.0));
  vec2 w1 = (1.0 / 6.0) * (3.0 * f3 - 6.0 * f2 + vec2(4.0));
  vec2 w2 = (1.0 / 6.0) * (-3.0 * f3 + 3.0 * f2 + 3.0 * f + vec2(1.0));
  vec2 w3 = (1.0 / 6.0) * f3;

  vec2 g0 = w0 + w1;
  vec2 g1 = w2 + w3;
  vec2 h0 = (w1 / max(g0, vec2(1e-5))) - vec2(0.5) + i;
  vec2 h1 = (w3 / max(g1, vec2(1e-5))) + vec2(1.5) + i;

  vec2 minUv = 0.5 * invCoarse;
  vec2 maxUv = vec2(1.0) - minUv;

  vec4 s00 = texture(u_coarseTex, clamp(h0 * invCoarse, minUv, maxUv));
  vec4 s10 = texture(u_coarseTex, clamp(vec2(h1.x, h0.y) * invCoarse, minUv, maxUv));
  vec4 s01 = texture(u_coarseTex, clamp(vec2(h0.x, h1.y) * invCoarse, minUv, maxUv));
  vec4 s11 = texture(u_coarseTex, clamp(h1 * invCoarse, minUv, maxUv));

  vec4 col = mix(mix(s11, s01, g0.x), mix(s10, s00, g0.x), g0.y);

  // Optional frosted glass tint, specular rim, and IGN debanding
  float tintAmt = clamp(u_tint.a, 0.0, 1.0);
  if (tintAmt > 0.001) {
    col.rgb = mix(col.rgb, u_tint.rgb, tintAmt);
  }
  float specAmt = clamp(u_glass.x, 0.0, 1.0);
  if (specAmt > 0.001) {
    float spec = pow(clamp(1.0 - uv.y, 0.0, 1.0), 4.0) * specAmt * 0.16;
    col.rgb += vec3(spec);
  }
  float dither = (ign(fragCoord) - 0.5) / 255.0;
  frag_color = vec4(clamp(col.rgb + vec3(dither), 0.0, 1.0), col.a);
}
