#version 300 es
precision highp float;
uniform float u_time;
out vec2 local;
flat out vec2 settings;
void main() {
  int k=gl_InstanceID;
  vec2 id=vec2(float(k%10),float(k/10));
  float phase=u_time*3.14159265+dot(id,vec2(.79,2.15));
  settings=vec2(.17+.055*cos(.5*phase),1.999*(1.+cos(.5*phase)));
  local=(vec2(float(gl_VertexID%2),float(gl_VertexID/2))-.5)*vec2(.64,.40);
  vec2 p=(id+.5+.075*vec2(cos(phase),sin(phase))+local)/vec2(10.,5.);
  gl_Position=vec4(p*2.-1.,0.,1.);
}
