#include <flutter/runtime_effect.glsl>
// Optional identical translucent overlays for the load sweep. Each layer
// animates independently and does a fixed amount of full-viewport work.
uniform vec4 u_params; // logical size, time, layer index
out vec4 frag_color;
void main(){
  vec2 p=FlutterFragCoord().xy/u_params.xy;
  float phase=u_params.z+.73*u_params.w;
  vec3 color=.5+.5*cos(vec3(1.4,2.3,3.7)+phase);
  float total=0.;
  for(int i=0;i<6;i++) {
    float a=phase+float(i)*1.0472;
    vec2 q=vec2(.53,.47)+vec2(.56,.44)*vec2(sin(1.9*a),cos(2.7*a+phase));
    vec2 d=(p-q)*vec2(1.7,1.);
    float r=dot(d,d);
    total+=exp(-r*26.)*(.5+.5*sin(80.*r+phase));
  }
  float alpha=min(.14,total*.085);
  frag_color=vec4(color*alpha,alpha);
}
