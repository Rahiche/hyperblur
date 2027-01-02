#include <flutter/runtime_effect.glsl>
uniform vec2 u_size;
uniform float u_mode;
uniform sampler2D u_src;
out vec4 frag_color;

#if defined(IMPELLER_GRAPHICS_BACKEND) && !defined(IMPELLER_TARGET_OPENGLES)
vec4 line(vec2 center, vec2 axis) {
  vec4 total = vec4(0.);
  for (int i=0; i<16; ++i) {
    total += textureLod(u_src, clamp(center+axis*(2.*float(i)-15.),vec2(.5),u_size-.5)/u_size, 0.);
  }
  return total/16.;
}

// A tile is 32x32. Width is a multiple of 32 and height a multiple
// of 16. Sample single rows and columns directly for exact clamping.
vec4 tile(vec2 cell) {
  vec2 p=32.*cell+16.;
  if (p.x<0. || p.x>=u_size.x) {
    if (p.y<0. || p.y>u_size.y) return textureLod(u_src,clamp(p,vec2(.5),u_size-.5)/u_size,0.);
    return line(p,vec2(0.,1.));
  }
  if (p.y<0. || p.y>u_size.y) return line(p,vec2(1.,0.));
  if (p.y==u_size.y) {
    vec4 row=textureLod(u_src,(p-vec2(0.,8.))/u_size,4.);
    return .5*(row+line(p+vec2(0.,32.),vec2(1.,0.)));
  }
  return textureLod(u_src,p/u_size,4.);
}

// Full separable sigma-64 residual at half-tile distances.
float tap(int i){
  const float w[7]=float[7](.19770035,.15226459,.09031957,.04126257,.01451851,.00393441,0.);
  return w[min(6, i<0 ? -1-i : i)];
}
vec4 independent(vec2 knot) {
  vec4 sum=vec4(0.);
  for (int y=-6;y<6;y++){
    vec4 row=vec4(0.);
    for(int x=-6;x<6;x++){
      row += tap(x)*tile(knot+vec2(x,y));
    }
    sum+=tap(y)*row;
  }
  return sum;
}

vec4 cooperative(vec2 knot){
  // Four neighboring knots need a 13x13 union. Stripe it by parity
  // across one 2x2 fragment quad (pad to 14x14 with zero weights).
  // Compute contributions to both horizontal destinations. dFdx gives
  // l_right - r_left on both lanes, so adding it to l_left + r_left
  // yields l_left + l_right. Subtracting gives the right result.
  // Repeat vertically. Requires quad alignment and uniform control flow.
  vec2 parity=mod(knot,2.);
  vec2 sign=1.-2.*parity;
  vec4 top=vec4(0.),bottom=vec4(0.);
  for(int j=-6;j<=6;j+=2){
    vec4 l=vec4(0.),r=vec4(0.);
    for(int i=-6;i<=6;i+=2){
      vec4 v=tile(knot+vec2(i,j));
      l+=tap(i+int(parity.x))*v;
      r+=tap(i+int(parity.x)-1)*v;
    }
    vec4 row=l+r+sign.x*dFdx(mix(r,l,parity.x));
    top+=tap(j+int(parity.y))*row;
    bottom+=tap(j+int(parity.y)-1)*row;
  }
  return top+bottom+sign.y*dFdy(mix(bottom,top,parity.y));
}
void main(){
  vec2 knot=floor(FlutterFragCoord().xy)-2.;
  if (textureQueryLevels(u_src)<5) {
    frag_color=vec4(1.,0.,1.,1.);
    return;
  }
  frag_color=u_mode<.5 ? independent(knot) : cooperative(knot);
}
#else
void main(){frag_color=texture(u_src,FlutterFragCoord().xy/u_size);}
#endif
