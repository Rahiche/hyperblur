#include <flutter/runtime_effect.glsl>
uniform vec2 sizePx;
uniform vec2 axis;
uniform float spacing;
uniform float pairs;
uniform vec2 taps[18];
uniform sampler2D inputImage;
out vec4 fragColor;

void main() {
  vec2 cell = floor(FlutterFragCoord().xy);
  vec2 p = mix(cell+0.5,(cell-1.0)*spacing+2.0,axis)/sizePx;
  vec4 sum = vec4(0.0);
  for (int i=0;i<18;i++) {
    if (float(i) < pairs) {
      vec2 d = (axis*taps[i].x)/sizePx;
      sum += (texture(inputImage,p+d)+texture(inputImage,p-d))*taps[i].y;
    }
  }
  fragColor = sum;
}
