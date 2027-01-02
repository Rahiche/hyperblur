#include <flutter/runtime_effect.glsl>
uniform vec2 sizePx;
uniform sampler2D inputImage;
out vec4 fragColor;

// Three paired reads per axis. The 6-pixel footprint sums to the
// same weight at every phase when we step by four.
vec4 row(vec2 p, vec2 dx) {
  return 0.5*texture(inputImage,p) +
         0.25*(texture(inputImage,p+dx)+texture(inputImage,p-dx));
}
void main() {
  vec2 p = (floor(FlutterFragCoord().xy)*4.0 - 14.0)/sizePx;
  vec2 dx = vec2(1.75/sizePx.x,0.0);
  vec2 dy = vec2(0.0,1.75/sizePx.y);
  fragColor = 0.5*row(p,dx) + 0.25*(row(p+dy,dx)+row(p-dy,dx));
}
