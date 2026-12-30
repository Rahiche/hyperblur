#include <flutter/runtime_effect.glsl>
uniform vec2 u_state; // image width and translation in pixels
out vec4 frag_color;

void main(){
  vec2 pixel=floor(FlutterFragCoord().xy);
  vec2 p=pixel-vec2(u_state.y,0);
  vec2 cell=floor(p/32.);
  vec2 block=floor(mod(p,32.)/2.);
  vec4 bits=vec4(1.,2.,4.,8.);
  float phase=mod(cell.x,4.)*4.+mod(cell.y,4.);
  vec4 shift=mod(floor(phase/bits),2.);
  shift=vec4(dot(shift,vec4(1.)),shift.x+shift.y,shift.y,shift.x+shift.z);
  vec4 b=mod(floor(block.y/bits),2.);
  float j=dot(bits,mod(b.ywxz+dot(b,vec4(1.))+shift,2.));
  // Red calibration edge, green 1px comb, blue mask aligned to spectral.
  frag_color=vec4(step(floor(u_state.x*.5),pixel.x),1.-step(1.,mod(p.x,32.)),
                 1.-step(.5,abs(j-block.x)),1.);
}
