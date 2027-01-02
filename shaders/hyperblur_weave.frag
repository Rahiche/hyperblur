#include <flutter/runtime_effect.glsl>

// Eight 2x2 footprints in a 32x32 tile. Neighboring tile rows carry
// complementary columns and neighboring tile columns complementary rows.
uniform vec2 u_size;
uniform sampler2D u_source;
out vec4 frag_color;

void main() {
  vec2 cell = floor(FlutterFragCoord().xy) - 6.;
  vec2 inv = 1. / u_size;
  vec2 origin = 32. * cell + 1.;
  vec2 bit = mod(cell, 2.);
  vec2 next = mod(floor(cell * .5), 2.);
  float high = mod(floor(cell.x * .25), 2.);
  // Three shift bits. Modulo two addition implements XOR on SkSL too.
  vec3 shift = vec3(bit.x + next.x + high + next.y,
                    bit.x + bit.y + high + next.y, next.x + next.y);
  vec3 bits = vec3(1., 2., 4.);
  vec4 total = vec4(0.);
  for (int k = 0; k < 2; ++k) {
    vec4 row = k == 0 ? vec4(0., 6., 4., 7.) : vec4(1., 5., 2., 3.);
    vec4 sub = k == 0 ? vec4(0., 1., 1., 0.) : vec4(0., 1., 0., 1.);
    for (int l = 0; l < 4; ++l) {
      float i = float(4*k+l);
      float j = dot(bits, mod(floor(row[l] / bits) + shift, 2.));
      float x = 2.*i + mod(sub[l] + bit.y, 2.);
      float y = 2.*j + mod(j + bit.x + step(2., j) - step(4., j), 2.);
      total += texture(u_source, (origin + 2.*vec2(x, y)) * inv);
    }
  }
  frag_color = total * .125;
}
