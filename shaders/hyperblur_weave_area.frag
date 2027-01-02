#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform float u_level;
uniform sampler2D u_base;     // linear, no mip selection
uniform sampler2D u_pyramid;  // linear with mip selection
out vec4 frag_color;

// Nonoverlapping 2×2 footprints. Clamp the source before averaging,
// including the final partial tile and the six-tile halo.
vec4 full(vec2 origin, vec2 inv) {
  vec4 total = vec4(0.);
  for (int y = 0; y < 16; ++y) {
    vec4 row = vec4(0.);
    for (int x = 0; x < 16; ++x) {
      vec2 p = origin + 1. + 2. * vec2(float(x), float(y));
      row += texture(u_base, p * inv);
    }
    total += row;
  }
  return total / 256.;
}

vec4 tile(vec2 origin, vec2 center, vec2 inv) {
#if defined(IMPELLER_GRAPHICS_BACKEND) && !defined(IMPELLER_TARGET_OPENGLES)
  // An aligned level-4 texel covers 16×16 source pixels. Reading the
  // junction of four of them integrates one entire 32×32 tile. At level
  // 3 the same construction covers 16×16, so use four junctions.
  if (u_level > 0. && all(lessThanEqual(origin + 32., u_size))) {
    int levels = textureQueryLevels(u_pyramid);
    if (u_level == 4. && levels > 4) {
      return textureLod(u_pyramid, center * inv, 4.);
    }
    if (levels > 3) {
      vec2 r = vec2(8., -8.);
      return .25 * (textureLod(u_pyramid, (center - 8.) * inv, 3.) +
                    textureLod(u_pyramid, (center + 8.) * inv, 3.) +
                    textureLod(u_pyramid, (center - r) * inv, 3.) +
                    textureLod(u_pyramid, (center + r) * inv, 3.));
    }
  }
#else
  // Keep the two-sampler binding layout on simple-sampling backends.
  // Dart only requests nonnegative levels. These backends use full().
  if (u_level < 0.) return texture(u_pyramid, center * inv);
#endif
  return full(origin, inv);
}

void main() {
  vec2 origin = 32. * (floor(FlutterFragCoord().xy) - 6.);
  vec2 center = origin + 16.;
  vec2 inv = 1. / u_size;
  bvec2 outside = bvec2(origin.x < 0. || origin.x >= u_size.x,
                        origin.y < 0. || origin.y >= u_size.y);
  if (outside.x && outside.y) {
    frag_color = texture(u_base, center * inv);
  } else if (outside.x || outside.y) {
    // The halo must repeat the edge pixel, not an entire mip texel.
    vec2 axis = outside.x ? vec2(0., 1.) : vec2(1., 0.);
    vec4 sum = vec4(0.);
    for (int i = 0; i < 16; ++i) {
      sum += texture(u_base, (center + (2. * float(i) - 15.) * axis) * inv);
    }
    frag_color = sum / 16.;
  } else {
    frag_color = tile(origin, center, inv);
  }
}
