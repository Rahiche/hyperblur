#include <flutter/runtime_effect.glsl>

// A sample exactly between four pixel centers is their 2 x 2 mean.
// Bind with bilinear filtering and clamped addressing. For step=8 take
// sixteen such means, then four at step=4. No pre-resized input.
uniform vec4 u_params; // input width, input height, step, guard cells
uniform sampler2D u_image;
out vec4 frag_color;
vec4 block(vec2 p, vec2 inv) {
  return texture(u_image,p*inv)+texture(u_image,(p+vec2(2.,0.))*inv)
        +texture(u_image,(p+vec2(0.,2.))*inv)+texture(u_image,(p+vec2(2.))*inv);
}
void main(){
  vec2 p=(floor(FlutterFragCoord().xy)-u_params.w)*u_params.z + 1.;
  vec2 inv=1./u_params.xy;
  vec4 value=block(p,inv);
  if(u_params.z>4.){
    value+=block(p+vec2(4.,0.),inv)+block(p+vec2(0.,4.),inv)+block(p+vec2(4.),inv);
    value*=.25;
  }
  frag_color=value*.25;
}
