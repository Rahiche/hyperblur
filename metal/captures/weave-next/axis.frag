#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform vec3 u_offsets;
uniform vec3 u_weights;
uniform float u_vertical;
uniform sampler2D u_input;
out vec4 frag_color;
vec4 pairAt(vec2 p, vec2 axis) {
  return texture(u_input,p+axis)+texture(u_input,p-axis);
}
void main(){
  vec2 axis=vec2(1.-u_vertical,u_vertical);
  vec2 p=(floor(FlutterFragCoord().xy)+.5+5.5*axis)/u_size;
  vec2 delta=axis/u_size;
  frag_color=u_weights.x*pairAt(p,u_offsets.x*delta)
            +u_weights.y*pairAt(p,u_offsets.y*delta)
            +u_weights.z*pairAt(p,u_offsets.z*delta);
}
