#include <flutter/runtime_effect.glsl>
// Simpler controls. Blend cell averages at the cellCenter of the clamped
// sample positions. Subdivide a 32x32 cell into 16 squares for quadrature.
uniform vec2 u_size;
uniform float u_count;
uniform sampler2D u_a;
uniform sampler2D u_b;
uniform sampler2D u_mask;
out vec4 frag_color;
vec2 cellCenter(vec2 origin,float n){
  vec2 extent=clamp(u_size-origin,0.,n);
  return clamp(origin+(extent*extent*.5+(n-extent)*(extent-.5))/n,vec2(.5),u_size-.5);
}
void main(){
  vec2 p=floor(FlutterFragCoord().xy);
  vec2 count=ceil(u_size/32.);
  vec2 sumDim=(count+4.)*u_count;
  vec3 total=vec3(0.);
  for(int i=0;i<16;i++){
    if(float(i)>=u_count*u_count)break;
    vec2 q=p*u_count+vec2(mod(float(i),u_count),floor(float(i)/u_count));
    float n=32./u_count;
    vec2 xy=cellCenter(q*n-64.,n);
    float m=texture(u_mask,(xy/32.+.5)/(count+1.)).r;
    vec2 uv=(q+.5)/sumDim;
    total+=mix(texture(u_a,uv).rgb,texture(u_b,uv).rgb,m);
  }
  frag_color=vec4(total/(u_count*u_count),1.);
}
