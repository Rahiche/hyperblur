#version 300 es
precision highp float;
precision highp sampler2D;
uniform sampler2D u_sheet;
uniform vec2 u_size;
uniform vec2 u_start;
uniform float u_clear;
in vec2 local;
flat in vec2 settings;
out vec4 frag_color;
void main(){
  float a=settings.x,b=.174;
  float f=dot(local,local)+a*a-sqrt(4.*a*a*local.x*local.x+b*b*b*b);
  if(f>=.005){frag_color=vec4(0.);return;}
  vec2 dim=ceil(u_size/32.)+4.;
  float level=settings.y;
  vec2 q=((gl_FragCoord.xy-u_start)/32.+2.)/dim;
  q.y=(q.y+floor(level))*.2;
  vec3 blur=mix(texture(u_sheet,q).rgb,texture(u_sheet,q+vec2(0.,.2)).rgb,fract(level));
  float alpha=(1.-u_clear)*(1.-smoothstep(-.002,.002,f));
  float rim=.8*(1.-smoothstep(.001,.005,abs(f)));
  frag_color=mix(vec4(alpha*blur,alpha),vec4(.85,.96,1.,1.),rim);
}
