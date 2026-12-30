#include <flutter/runtime_effect.glsl>

// A sample exactly between four pixel centers is their 2 x 2 mean.
// Bind with bilinear filtering and clamped addressing. For step=8 take
// sixteen such means, then four at step=4. No pre-resized input.
uniform vec4 u_params; // input width, input height, step, guard cells
uniform float u_outer; // second pass only, zero selects a box
uniform vec2 u_gridOrigin; // first output tile in full grid coordinates
uniform sampler2D u_image;
out vec4 frag_color;
vec4 block(vec2 p, vec2 inv) {
  return texture(u_image,p*inv)+texture(u_image,(p+vec2(2.,0.))*inv)
        +texture(u_image,(p+vec2(0.,2.))*inv)+texture(u_image,(p+vec2(2.))*inv);
}
void main(){
  vec2 p=(floor(FlutterFragCoord().xy)+u_gridOrigin-u_params.w)*u_params.z + 1.;
  vec2 inv=1./u_params.xy;
  if(u_outer>0.){
    // Symmetric 8-bin weights [a,b,1/4-b,1/4-a,...]. Pair adjacent
    // bins with bilinear samples. Clamping includes both guard cells.
    float a=u_outer, b=.1875-3.*a, h=a+b, k=.5-h;
    vec2 left=vec2(-1.5+b/h,.5+(.25-a)/k);
    vec4 offset=vec4(left,4.-left.yx);
    vec4 w=vec4(h,k,k,h);
    vec4 sum=vec4(0.);
    for(int y=0;y<4;y++){
      for(int x=0;x<4;x++){
        vec2 uv=(p-1.+vec2(offset[x],offset[y]))*inv;
        sum+=texture(u_image,uv)*(w[x]*w[y]);
      }
    }
    frag_color=sum;
    return;
  }
  vec4 value=block(p,inv);
  if(u_params.z>4.){
    value+=block(p+vec2(4.,0.),inv)+block(p+vec2(0.,4.),inv)+block(p+vec2(4.),inv);
    value*=.25;
  }
  frag_color=value*.25;
}
