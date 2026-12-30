#include <flutter/runtime_effect.glsl>
// No image samplers. Every background pixel is generated at the window's
// physical resolution. Coordinates use a 960x540 design space.
uniform vec2 u_size;
uniform float u_time;
uniform float u_scene;
#ifdef HB_PAN
uniform vec2 u_pan;
#endif
out vec4 frag_color;
const float tau=6.283185307;
float hash(vec2 p){
  vec3 t=fract(p.xyx*vec3(.1031,.1030,.0973));
  t+=dot(t,t.yzx+33.33);
  return fract((t.x+t.y)*t.z);
}
float noise1(float x){
  float p=floor(x);
  return mix(hash(vec2(p,1)),hash(vec2(p+1.,1)),smoothstep(0.,1.,fract(x)));
}
vec3 city(vec2 p,float t){
  float y=min(p.y,818.-p.y);
  float x=p.x+46.*sin(t);
  if(p.y>409.) x+=5.*sin(p.y*1.4+3.*t)+7.*sin(p.y*.6+4.*t);
  vec3 col=mix(vec3(.045,.048,.20),vec3(.63,.21,.56),smoothstep(10.,390.,y));
  float sun=length(vec2(x-660.,y-182.));
  col+=vec3(.96,.29,.16)*exp(-sun*.009);
  col=mix(col,mix(vec3(1.,.92,.62),vec3(1.,.32,.34),smoothstep(95.,230.,y)),
          (1.-smoothstep(87.,88.,sun))*smoothstep(.4,1.,mod(y,10.)));
  for(int layer=0;layer<3;layer++){
    float l=float(layer);
    float w=34.+16.*l;
    float z=x+130.*l+30.*l*sin(t);
    float id=floor(z/w);
    float cx=mod(z,w);
    float h=74.+74.*l+(236.-33.*l)*hash(vec2(id,1.+l));
    float width=w*(.69+.26*hash(vec2(id,l)));
    float side=width-cx;
    if(y<h||side<0.)continue;
    vec3 wall=mix(vec3(.19,.14,.39),vec3(.032,.058,.135),.17+.35*l);
    float light=hash(vec2(id,5.+l));
    vec3 neon=mix(vec3(.12,.92,1.),vec3(1.,.14,.54),smoothstep(.25,.8,light));
    vec2 grid=vec2(cx,y-h)/vec2(5.+l*1.5,7.+l*2.);
    float lit=step(.51,hash(floor(grid)+vec2(id,l)));
    vec2 pane=step(vec2(.18,.47),fract(grid));
    wall+=neon*(.025+.62*lit*pane.x*pane.y);
    float edge=min(side,abs(cx-.7*width));
    wall+=neon*(.37*exp(-edge*.16)+.78*exp(-edge*1.6));
    if(y-h<1.25)wall+=neon;
    if(cx<.22*width && y>h+21. && y<h+97.){
      wall=neon*(.55+.30*step(.37,fract((y-h)/11.)));
    }
    col=wall;
  }
  if(p.y>409.)col*=vec3(.77,.82,1.)*(.62+.38*hash(vec2(floor(p.y*1.3),3.)));
  float road=abs(p.y-407.);
  col+=vec3(1.,.23,.11)*exp(-road*.33)*(.3+.7*step(.46,fract(x*.004+t*.31831)));
  return col;
}
vec3 tide(vec2 p,float t){
  vec2 uv=p/vec2(960,540);
  vec3 col=vec3(.035,.041,.143);
  for(int i=0;i<5;i++){
    float k=float(i);
    float a=t+k*1.256637;
    vec3 dye=.54+.46*cos(vec3(.5,2.6,4.7)+k*1.41);
    vec2 center=vec2(.5+.42*cos(a),.5+.32*sin(a*2.));
    vec2 q=uv-center;
    col+=dye*exp(-5.1*dot(q,q))*.65;
  }
  float phase=p.x*.007+t+uv.y*1.32;
  float height=255.+135.*cos(phase)+54.*sin(phase*2.3-3.3*t);
  float d=p.y-height;
  float bands=pow(max(0.,.5+.5*cos(d*1.08)),11.);
  col+=mix(vec3(.3,.76,1.),vec3(1.,.68,.23),uv.x)*exp(-abs(d)*.016)*(.42+bands*.63);
  col+=vec3(.69,.42,.92)*exp(-abs(d-77.)*.56);
  return col;
}
vec3 peaks(vec2 p,float t){
  float y=min(p.y,790.-p.y);
  float x=p.x+42.*cos(t);
  if(p.y>395.)x+=8.*sin(p.y*.43+3.*t)+6.*(hash(floor(vec2(x/29.,p.y*1.25)))-.5);
  vec3 col=mix(vec3(.075,.17,.40),vec3(1.,.54,.35),smoothstep(5.,305.,y));
  float sun=length(vec2(x-287.,y-198.));
  col+=vec3(.96,.38,.15)*exp(-sun*.012);
  if(sun<49.)col=vec3(1.,.98,.79);
  for(int layer=0;layer<5;layer++){
    float l=float(layer);
    float z=x+230.*l+19.*l*cos(t);
    float ridge=78.+58.*l+102.*noise1(z*.008)+46.*noise1(z*.016)+15.*noise1(z*.04)
               +6.*noise1(z*.105)+3.*noise1(z*.45);
    float depth=y-ridge;
    vec3 rock=mix(vec3(.54,.39,.57),vec3(.018,.085,.16),l*.245);
    if(depth>0.){
      col=rock+vec3(.14,.12,.14)*smoothstep(0.,80.,depth);
      float snow=32.*noise1(z*.05-y*.04)+6.*noise1(z*.25);
      if(layer<2 && depth<snow)col=mix(vec3(.95,.76,.68),vec3(.62,.64,.8),noise1(z*.033));
      if(layer>=3) col*=.9+.1*step(.35,noise1(z*.24));
    }
  }
  if(p.y>395.) col=col*vec3(.85,.96,1.13)+.06*hash(vec2(2.,floor(p.y)));
  return col;
}
void main(){
  vec2 pixel=FlutterFragCoord().xy;
#ifdef HB_PAN
  pixel+=u_pan;
#endif
  vec2 p=pixel/u_size*vec2(960.,540.);
  float t=u_time*tau/8.;
  vec3 col=u_scene<.5?city(p,t):u_scene<1.5?tide(p,t):peaks(p,t);
  vec2 q=p+vec2(112.*sin(t),58.*cos(t));
  vec2 id=floor(q/42.);
  vec2 center=(vec2(hash(id),hash(id+vec2(9.,5.)))-.5)*34.;
  float dust=length(mod(q,42.)-21.-center);
  col+=vec3(.88,.96,1.)*exp(-dust*(.85+hash(id)));
  frag_color=vec4(clamp(col,0.,1.),1.);
}
