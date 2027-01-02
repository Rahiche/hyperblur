#include <flutter/runtime_effect.glsl>
uniform vec2 sizePx;
uniform sampler2D inputImage;
out vec4 fragColor;

void main() {
  vec2 cell = floor(FlutterFragCoord().xy);
  vec2 p = (cell*2.0+1.0)/sizePx;
  vec2 d = vec2(0.75)/sizePx;
  vec2 e = vec2(d.x,-d.y);
  fragColor = 0.25*(texture(inputImage,p+d)+texture(inputImage,p-d)
                    +texture(inputImage,p+e)+texture(inputImage,p-e));
}
