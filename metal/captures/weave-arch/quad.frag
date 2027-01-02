#extension GL_KHR_shader_subgroup_quad : require
#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform sampler2D u_tex;
out vec4 frag_color;
void main(){
  vec2 uv = FlutterFragCoord().xy/u_size;
  vec4 c = textureLod(u_tex,uv,4.);
  frag_color = subgroupQuadBroadcast(c,0u);
}
