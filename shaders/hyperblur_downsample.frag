#include <flutter/runtime_effect.glsl>

// Dense 1x, 2x or 4x block reduction, or a row/column stratified sparse
// reduction for powers of two up to 32. Read at texel centers on all engines.
uniform vec2 u_srcSize;
uniform vec4 u_params; // block width, number of sparse permutations, decode, edge flags
uniform float u_guard;
uniform float u_spectral;
uniform vec2 u_gridOrigin; // first output tile in full grid coordinates
uniform sampler2D u_srcTex;
out vec4 frag_color;

vec4 fetchSource(vec2 p) {
  vec2 pad = vec2(mod(u_params.w, 2.0), floor(u_params.w / 2.0));
  vec4 c = texture(u_srcTex, clamp(p + 0.5, vec2(0.5), u_srcSize - pad - 0.5) / u_srcSize);
  if (u_params.z > 0.5) {
    vec3 s = clamp(c.rgb / max(c.a, 0.0001), 0.0, 1.0);
    c.rgb = mix(s / 12.92, pow((s + 0.055) / 1.055, vec3(2.4)),
                step(vec3(0.04045), s)) * c.a;
  }
  return c;
}

void main() {
  vec2 cell = floor(FlutterFragCoord().xy) + u_gridOrigin - u_guard;
  float width = u_params.x;
  vec2 origin = cell * width;
  vec4 sum = vec4(0.0);
  // Four-bit digital net for balanced 32x32 tiles. Implement XOR with
  // per-bit arithmetic for SkSL. Sixteen 2x2 footprints, all 16 phases
  // within every 4x4 neighborhood of whole tiles. See RESULTS.md.
  if (width == 32.0 && u_params.y == 2.0) {
    vec4 bits = vec4(1.0, 2.0, 4.0, 8.0);
    float phase = mod(cell.x, 4.0) * 4.0 + mod(cell.y, 4.0);
    vec4 shift = mod(floor(phase / bits), 2.0);
    // Columns of A over GF(2), least significant bit first: 11,7,9,1.
    if (u_spectral > 0.5) {
      shift = vec4(dot(shift, vec4(1.0)), shift.x + shift.y,
                   shift.y, shift.x + shift.z);
    }
    for (int k = 0; k < 16; ++k) {
      vec4 b = mod(floor(float(k) / bits), 2.0);
      // Adding parity gives F columns 11,14,7,13 or 7,11,13,14.
      vec4 perm = u_spectral > 0.5 ? b.ywxz : b.wzyx;
      vec4 mask = mod(perm + dot(b, vec4(1.0)) + shift, 2.0);
      float x = dot(bits, mask);
      vec2 p = origin + 2.0 * vec2(x, float(k));
      sum += fetchSource(p) + fetchSource(p + vec2(1,0))
           + fetchSource(p + vec2(0,1)) + fetchSource(p + vec2(1,1));
    }
    frag_color = sum / 64.0;
    return;
  }
  if (u_params.y > 0.5) {
    // Odd steps are coprime to a power-of-two width. Each permutation
    // touches every row and column once, even for a fixed, static image.
    float seed = fract(dot(cell, vec2(0.754877666, 0.569840296)));
    float start = floor(seed * width);
    float stride = 1.0 + 2.0 * floor(fract(seed * 17.0 + 0.3) * width * 0.5);
    for (int i = 0; i < 32; ++i) {
      float y = float(i);
      if (y >= width) break;
      float x = mod(start + y * stride, width);
      sum += fetchSource(origin + vec2(x, y));
      if (u_params.y > 1.5) {
        sum += fetchSource(origin + vec2(mod(x + width * 0.5, width), y));
      }
    }
    frag_color = sum / (width * u_params.y);
    return;
  }
  for (int j = 0; j < 4; ++j) {
    if (float(j) >= width) break;
    for (int i = 0; i < 4; ++i) {
      if (float(i) >= width) break;
      sum += fetchSource(origin + vec2(float(i), float(j)));
    }
  }
  frag_color = sum / (width * width);
}
