// Full framebuffer. Each of 10 x 5 cells has a moving liquid pair.
// Read adjacent bands of the five-level atlas within the glass.
uniform sampler2D u_a;
uniform sampler2D u_b;
uniform sampler2D u_mask;
uniform sampler2D u_sheet;
uniform vec2 u_size;
uniform float u_time;
uniform float u_copy;
uniform float u_clear;
out vec4 frag_color;
void main(){
  vec2 pixel=gl_FragCoord.xy;
  vec2 uv=pixel/u_size;
  vec3 color=texture(u_a,uv).rgb;
  if(u_copy<.5){
    float m=texture(u_mask,(pixel/32.+.5)/(ceil(u_size/32.)+1.)).r;
    color=mix(color,texture(u_b,uv).rgb,m);
  }
  vec2 g=uv*vec2(10.,5.);
  vec2 id=floor(g);
  float phase=u_time*3.14159265+dot(id,vec2(.79,2.15));
  vec2 p=fract(g)-.5-.075*vec2(cos(phase),sin(phase));
  float a=.17+.055*cos(phase*.5);
  float b=.174;
  float f=dot(p,p)+a*a-sqrt(4.*a*a*p.x*p.x+b*b*b*b);
  if(f<.005){
    if(u_clear<.5){
      vec2 dim=ceil(u_size/32.)+4.;
      float level=1.999*(1.+cos(.5*phase));
      vec2 q=(pixel/32.+2.)/dim;
      q.y=(q.y+floor(level))*.2;
      vec3 low=texture(u_sheet,q).rgb;
      vec3 high=texture(u_sheet,q+vec2(0.,.2)).rgb;
      vec3 blur=mix(low,high,fract(level));
      color=mix(color,blur,1.-smoothstep(-.002,.002,f));
    }
    color=mix(color,vec3(.85,.96,1.),.8*(1.-smoothstep(.001,.005,abs(f))));
  }
  frag_color=vec4(color,1.);
}
