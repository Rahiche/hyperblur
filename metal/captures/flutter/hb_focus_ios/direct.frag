#include <flutter/runtime_effect.glsl>

// One linear read at a 2x2 footprint center. No time-varying seeds.
uniform vec2 u_size;
uniform float u_pattern; // 0 spectral, 1 shuffled, 2 eight reads, 3 minimax
uniform vec2 u_gridOrigin; // first output tile in full grid coordinates
uniform sampler2D u_src;
out vec4 frag_color;

vec4 offsets(vec2 cell) {
  vec4 s=mod(cell.x*vec4(37.,101.,53.,73.)+
             cell.y*vec4(59.,29.,113.,47.)+vec4(5.,17.,83.,131.),251.);
  s=mod(s*s+vec4(23.,37.,47.,53.),251.);
  return mod(s*s,251.);
}


uniform sampler2D u_b;
uniform sampler2D u_mask;
vec4 readBlend(vec2 uv){
  vec2 p=clamp(uv*u_size,vec2(.5),u_size-.5);
  float m=texture(u_mask,(p/32.+.5)/(ceil(u_size/32.)+1.)).r;
  return mix(texture(u_src,uv),texture(u_b,uv),m);
}
void main() {
  vec2 cell=floor(FlutterFragCoord().xy)+u_gridOrigin-2.;
  vec2 origin=32.*cell+1.;
  vec2 inv=1./u_size;
  vec4 sum=vec4(0.);
  if (u_pattern>2.5) {
    // Nonlinear permutation with the minimum worst prefix discrepancy
    // sum over all 16 XOR translations. See benchmarks/scale/minimax.cpp.
    vec4 bits=vec4(1.,2.,4.,8.);
    float phase=mod(cell.x,4.)*4.+mod(cell.y,4.);
    vec4 s=mod(floor(phase/bits),2.);
    vec4 shift=s.x*vec4(1.)+s.y*vec4(0.,1.,1.,0.)+
               s.z*vec4(1.,1.,0.,0.)+s.w*vec4(1.,0.,1.,1.);
    for (int j=0;j<4;j++) {
      vec4 row=j==0?vec4(6.,10.,1.,13.):j==1?vec4(8.,2.,15.,5.):
               j==2?vec4(3.,9.,4.,14.):vec4(11.,7.,12.,0.);
      for (int i=0;i<4;i++) {
        float x=dot(bits,mod(floor(row[i]/bits)+shift,2.));
        sum+=readBlend((origin+2.*vec2(x,float(j*4+i)))*inv);
      }
    }
  } else if (u_pattern<.5) {
    // Same footprints as the explicit spectral reducer.
    vec4 bits=vec4(1.,2.,4.,8.);
    float phase=mod(cell.x,4.)*4.+mod(cell.y,4.);
    vec4 shift=mod(floor(phase/bits),2.);
    shift=vec4(dot(shift,vec4(1.)),shift.x+shift.y,shift.y,shift.x+shift.z);
    for (int k=0;k<16;k++) {
      vec4 b=mod(floor(float(k)/bits),2.);
      float x=dot(bits,mod(b.ywxz+dot(b,vec4(1.))+shift,2.));
      sum+=readBlend((origin+2.*vec2(x,float(k)))*inv);
    }
  } else {
    // Permute within each stratum. In the full version each row and
    // column of 2x2 footprints is represented exactly once per tile.
    vec4 u=offsets(cell);
    vec4 v=offsets(cell.yx+vec2(67.,97.));
    float step=u_pattern>1.5 ? 2. : 1.;
    for (int j=0;j<4;j++) {
      if (float(j)*step>=4.) break;
      for (int i=0;i<4;i++) {
        float x=4.*float(i)+mod(step*float(j)+u[i],4.);
        float y=4.*step*float(j)+mod(step*float(i)+v[j],4.*step);
        sum+=readBlend((origin+2.*vec2(x,y))*inv);
      }
    }
    sum*=step;
  }
  frag_color=sum/16.;
}
