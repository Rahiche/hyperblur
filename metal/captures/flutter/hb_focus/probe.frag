#include <flutter/runtime_effect.glsl>
uniform vec2 u_state; // image width and translation in pixels
uniform float u_checks;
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
  if (u_checks>0.5) {
    // Independent evaluation of the adversarial mask and 3x5 checker.
    float q=block.y;
    float idx=q<1.?6.:q<2.?10.:q<3.?1.:q<4.?13.:
              q<5.?8.:q<6.?2.:q<7.?15.:q<8.?5.:
              q<9.?3.:q<10.?9.:q<11.?4.:q<12.?14.:
              q<13.?11.:q<14.?7.:q<15.?12.:0.;
    float a=phase<1.?0.:phase<2.?15.:phase<3.?6.:phase<4.?9.:
            phase<5.?3.:phase<6.?12.:phase<7.?5.:phase<8.?10.:
            phase<9.?13.:phase<10.?2.:phase<11.?11.:phase<12.?4.:
            phase<13.?14.:phase<14.?1.:phase<15.?8.:7.;
    j=dot(bits,mod(floor(idx/bits)+floor(a/bits),2.));
    frag_color=vec4(0.,mod(floor(p.x/3.)+floor(p.y/5.),2.),
                    1.-step(.5,abs(j-block.x)),1.);
    return;
  }
  // Red calibration edge, green 1px comb, blue mask aligned to spectral.
  frag_color=vec4(step(floor(u_state.x*.5),pixel.x),1.-step(1.,mod(p.x,32.)),
                 1.-step(.5,abs(j-block.x)),1.);
}
