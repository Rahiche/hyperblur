#include <metal_stdlib>
using namespace metal;
constexpr sampler linearEdge(coord::normalized, filter::linear, address::clamp_to_edge);
struct Pose { float4 pan,band; };
struct Bank {float levels,den; float x[7]; float taps[7][10];};

kernel void source(texture2d<float> city, texture2d<float> alps,texture2d<float,access::write> dst,constant Pose &p,uint2 xy [[thread_position_in_grid]]) {
 float2 uv=(float2(xy)+0.5f)/float2(dst.get_width(),dst.get_height());
 float2 a=(uv-.5f)*(.635f+.025f*p.pan.y)+.5f+float2(.161f*p.pan.x,.051f*p.pan.y);
 float2 b=(uv-.5f)*(.645f-.018f*p.pan.y)+.5f+float2(.16f*p.pan.x,-.048f*p.pan.y);
 float s=smoothstep(.28f,.72f,p.pan.z);
 dst.write(mix(city.sample(linearEdge,a),alps.sample(linearEdge,b),s),xy);
}

// Stratified antialiasing into one shared working grid.
kernel void shrink(texture2d<float> src,texture2d<float,access::write> dst,constant float& step,uint2 xy [[thread_position_in_grid]]) {
 float2 wh=float2(src.get_width(),src.get_height());
 float4 acc=0;
 for(int i=0;i<4;i++)for(int j=0;j<4;j++){
  float2 uv=(float2(xy)+(float2(i,j)+.5f)*.25f)*float(step)/wh;
  acc+=src.sample(linearEdge,uv);
 }
 dst.write(acc*.0625f,xy);
}

kernel void rowPass(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint3 xyz [[thread_position_in_grid]]) {
 uint2 uv=xyz.xy;
 constant float *a=b.taps[xyz.z];
 float4 result=src.read(uv)*a[0];
 #pragma unroll
 for(uint j=1;j<=9;j++) {
  uint left=max(uv.x,j)-j, right=min(uv.x+j,src.get_width()-1);
  result+=a[j]*(src.read(uint2(left,uv.y))+src.read(uint2(right,uv.y)));
 }
 dst.write(result,uv,xyz.z);
}
kernel void colPass(texture2d_array<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint3 xyz [[thread_position_in_grid]]) {
 uint2 uv=xyz.xy;
 constant float *a=b.taps[xyz.z];
 float4 result=src.read(uv,xyz.z)*a[0];
 #pragma unroll
 for(uint j=1;j<=9;j++) {
  uint above=max(uv.y,j)-j, below=min(uv.y+j,src.get_height()-1);
  result+=a[j]*(src.read(uint2(uv.x,above),xyz.z)+src.read(uint2(uv.x,below),xyz.z));
 }
 dst.write(result,uv,xyz.z);
}
inline float2 interval(float variance,constant Bank& b) {
 uint i=0;
 #pragma unroll
 for(uint j=1;j<=5;j++) i+=uint(variance>=b.x[j]);
 i=min(i,uint(b.levels)-2);
 float t=saturate((variance-b.x[i])/(b.x[i+1]-b.x[i]));
 return float2(float(i),round(t*b.den)/b.den);
}
// Spatial filtering only. Never rely on a sampler's fractional precision to blend levels.
kernel void focus(texture2d<float,access::read> src,texture2d_array<float> stack,texture2d<float,access::write> dst,constant Bank& b,constant Pose& p,uint2 xy [[thread_position_in_grid]]) {
 float2 center=float2(xy)+0.5f;
 float2 uv=center/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 info=interval(v,b);
 float2 grid=center/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 a=stack.sample(linearEdge,grid,uint(info.x));
 float4 c=stack.sample(linearEdge,grid,uint(info.x)+1);
 float4 blur=mix(a,c,info.y);
 dst.write(mix(src.read(xy),blur,smoothstep(.035f,.135f,d)),xy);
}
// Full precision path uses explicit spatial bilinear filtering on all devices.
inline float4 preciseRead(texture2d_array<float,access::read> tex,float2 coord,uint z) {
 float2 dims=float2(tex.get_width(),tex.get_height());
 float2 t=clamp(coord*dims-.5f,float2(0.f),dims-1.f);
 uint2 a=uint2(t), b=min(a+1,uint2(dims)-1);
 float2 f=fract(t);
 return mix(mix(tex.read(a,z),tex.read(uint2(b.x,a.y),z),f.x),
            mix(tex.read(uint2(a.x,b.y),z),tex.read(b,z),f.x),f.y);
}
kernel void focusPrecise(texture2d<float,access::read> src,texture2d_array<float,access::read> stack,texture2d<float,access::write> dst,constant Bank& b,constant Pose& p,uint2 xy [[thread_position_in_grid]]) {
 float2 center=float2(xy)+0.5f;
 float2 uv=center/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 info=interval(v,b);
 float2 grid=center/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 a=preciseRead(stack,grid,uint(info.x));
 float4 c=preciseRead(stack,grid,uint(info.x)+1);
 float4 blur=mix(a,c,info.y);
 dst.write(mix(src.read(xy),blur,smoothstep(.035f,.135f,d)),xy);
}
kernel void probe(texture2d_array<float,access::read> stack,constant Bank& b,constant float& v,device float4 *result,uint tid [[thread_position_in_grid]]) {
 float2 info=interval(v,b);
 float a=stack.read(uint2(9),uint(info.x)).r;
 float c=stack.read(uint2(9),uint(info.x)+1).r;
 result[tid]=float4(info,mix(a,c,info.y)*255.f,round(info.y*b.den));
}
struct V {float4 pos [[position]];float2 uv;};
vertex V vertexMain(uint id [[vertex_id]]) {
 float2 uv=float2((id<<1)&2,id&2);
 return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
}
fragment float4 show(V in [[stage_in]],texture2d<float> x,texture2d<float> y,constant uint& mode) {
 float4 a=x.sample(linearEdge,in.uv);
 if(mode==0)return a;
 float4 b=y.sample(linearEdge,in.uv);
 if(mode==2) return float4(abs(a.rgb-b.rgb)*128.f,1);
 if(abs(in.uv.x-.5f)<.0008f)return float4(1);
 return in.uv.x<.5f?a:b;
}

// Four exact sampled fields. All coefficients in the endpoint table are exact FP32 dyadics.
inline float4 fourWeights(float v,constant float4 *lut){
 float u = clamp((v-2.f)*(128.f/8.3125f),0.f,128.f);
 uint i=min(127u,uint(u));
 return mix(lut[i],lut[i+1],u-float(i));
}
kernel void blendFour(texture2d<float,access::read> src,texture2d_array<float,access::read> stack,texture2d<float,access::write> dst,constant float4 *lut,constant Pose& p,uint2 xy [[thread_position_in_grid]]){
 float2 uv=(float2(xy)+.5f)/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 grid=(float2(xy)+.5f)/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 k=fourWeights(v,lut);
 float4 blur=0.f;
 #pragma unroll
 for(uint i=0;i<4;i++) blur+=k[i]*preciseRead(stack,grid,i);
 dst.write(mix(src.read(xy),blur,smoothstep(.035f,.135f,d)),xy);
}

// Share the symmetric input tap pairs across four horizontal filters.
kernel void sharedFour(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint2 p [[thread_position_in_grid]]){
 float4 center=src.read(p);
 float4 sum[4];
 #pragma unroll
 for(uint n=0;n<4;n++) sum[n]=center*b.taps[n][0];
 #pragma unroll
 for(uint j=1;j<=9;j++){
  float4 pair=src.read(uint2(max(p.x,j)-j,p.y))+src.read(uint2(min(p.x+j,src.get_width()-1),p.y));
  #pragma unroll
  for(uint n=0;n<4;n++) sum[n]+=pair*b.taps[n][j];
 }
 #pragma unroll
 for(uint n=0;n<4;n++) dst.write(sum[n],p,n);
}

// One level per threadgroup, 16x16 pixels plus a vertical halo. No horizontal texture.
kernel void localPass(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint3 idx [[threadgroup_position_in_grid]],uint3 lane [[thread_position_in_threadgroup]]){
 threadgroup float4 temp[34][16];
 constant float *a=b.taps[idx.z];
 uint width=src.get_width(), height=src.get_height();
 uint x=idx.x*16+lane.x,y=idx.y*16+lane.y;
 for(uint row=lane.y;row<34;row+=16){
  uint yy=uint(clamp(int(idx.y*16+row)-9,0,int(height)-1));
  uint xx=min(width-1,x);
  float4 z=src.read(uint2(xx,yy))*a[0];
  #pragma unroll
  for(uint j=1;j<=9;j++)z+=a[j]*(src.read(uint2(max(xx,j)-j,yy))+src.read(uint2(min(width-1,xx+j),yy)));
  temp[row][lane.x]=z;
 }
 threadgroup_barrier(mem_flags::mem_threadgroup);
 if(x>=width || y>=height)return;
 uint q=lane.y+9;
 float4 z=temp[q][lane.x]*a[0];
 #pragma unroll
 for(uint j=1;j<=9;j++) z+=a[j]*(temp[q-j][lane.x]+temp[q+j][lane.x]);
 dst.write(z,uint2(x,y),idx.z);
}
kernel void sharedSix(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint2 p [[thread_position_in_grid]]){
 float4 center=src.read(p);
 float4 sum[6];
 #pragma unroll
 for(uint n=0;n<6;n++) sum[n]=center*b.taps[n][0];
 #pragma unroll
 for(uint j=1;j<=9;j++){
  float4 pair=src.read(uint2(max(p.x,j)-j,p.y))+src.read(uint2(min(p.x+j,src.get_width()-1),p.y));
  #pragma unroll
  for(uint n=0;n<6;n++) sum[n]+=pair*b.taps[n][j];
 }
 #pragma unroll
 for(uint n=0;n<6;n++) dst.write(sum[n],p,n);
}

kernel void sharedSeven(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint2 p [[thread_position_in_grid]]){
 float4 center=src.read(p);
 float4 sum[7];
 #pragma unroll
 for(uint n=0;n<7;n++) sum[n]=center*b.taps[n][0];
 #pragma unroll
 for(uint j=1;j<=9;j++){
  float4 pair=src.read(uint2(max(p.x,j)-j,p.y))+src.read(uint2(min(p.x+j,src.get_width()-1),p.y));
  #pragma unroll
  for(uint n=0;n<7;n++) sum[n]+=pair*b.taps[n][j];
 }
 #pragma unroll
 for(uint n=0;n<7;n++) dst.write(sum[n],p,n);
}


// Centered storage and approximate hardware sampling for the precision experiment.

kernel void sharedFourCenter(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint2 p [[thread_position_in_grid]]){
 float4 center=src.read(p);
 float4 sum[4];
 #pragma unroll
 for(uint n=0;n<4;n++) sum[n]=center*b.taps[n][0];
 #pragma unroll
 for(uint j=1;j<=9;j++){
  float4 pair=src.read(uint2(max(p.x,j)-j,p.y))+src.read(uint2(min(p.x+j,src.get_width()-1),p.y));
  #pragma unroll
  for(uint n=0;n<4;n++) sum[n]+=pair*b.taps[n][j];
 }
 #pragma unroll
 for(uint n=0;n<4;n++) dst.write(sum[n]-.5f,p,n);
}

kernel void sharedSixCenter(texture2d<float,access::read> src,texture2d_array<float,access::write> dst,constant Bank& b,uint2 p [[thread_position_in_grid]]){
 float4 center=src.read(p);
 float4 sum[6];
 #pragma unroll
 for(uint n=0;n<6;n++) sum[n]=center*b.taps[n][0];
 #pragma unroll
 for(uint j=1;j<=9;j++){
  float4 pair=src.read(uint2(max(p.x,j)-j,p.y))+src.read(uint2(min(p.x+j,src.get_width()-1),p.y));
  #pragma unroll
  for(uint n=0;n<6;n++) sum[n]+=pair*b.taps[n][j];
 }
 #pragma unroll
 for(uint n=0;n<6;n++) dst.write(sum[n]-.5f,p,n);
}

kernel void blendFourCenter(texture2d<float,access::read> src,texture2d_array<float,access::read> stack,texture2d<float,access::write> dst,constant float4 *lut,constant Pose& p,uint2 xy [[thread_position_in_grid]]){
 float2 uv=(float2(xy)+.5f)/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 grid=(float2(xy)+.5f)/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 k=fourWeights(v,lut);
 float4 blur=0.f;
 #pragma unroll
 for(uint i=0;i<4;i++) blur+=k[i]*preciseRead(stack,grid,i);
 dst.write(mix(src.read(xy),blur+.5f,smoothstep(.035f,.135f,d)),xy);
}

kernel void blendFourSampler(texture2d<float,access::read> src,texture2d_array<float> stack,texture2d<float,access::write> dst,constant float4 *lut,constant Pose& p,uint2 xy [[thread_position_in_grid]]){
 float2 uv=(float2(xy)+.5f)/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 grid=(float2(xy)+.5f)/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 k=fourWeights(v,lut);
 float4 blur=0.f;
 #pragma unroll
 for(uint i=0;i<4;i++) blur+=k[i]*stack.sample(linearEdge,grid,i);
 dst.write(mix(src.read(xy),blur+.5f,smoothstep(.035f,.135f,d)),xy);
}

kernel void focusPreciseCenter(texture2d<float,access::read> src,texture2d_array<float,access::read> stack,texture2d<float,access::write> dst,constant Bank& b,constant Pose& p,uint2 xy [[thread_position_in_grid]]) {
 float2 center=float2(xy)+0.5f;
 float2 uv=center/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 info=interval(v,b);
 float2 grid=center/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 a=preciseRead(stack,grid,uint(info.x));
 float4 c=preciseRead(stack,grid,uint(info.x)+1);
 float4 blur=mix(a,c,info.y);
 dst.write(mix(src.read(xy),blur+.5f,smoothstep(.035f,.135f,d)),xy);
}

kernel void focusPreciseSampler(texture2d<float,access::read> src,texture2d_array<float> stack,texture2d<float,access::write> dst,constant Bank& b,constant Pose& p,uint2 xy [[thread_position_in_grid]]) {
 float2 center=float2(xy)+0.5f;
 float2 uv=center/float2(src.get_width(),src.get_height());
 float d=abs(uv.y-p.band.x-p.band.y*(uv.x-.5f));
 float v=mix(2.f,10.3125f,smoothstep(.085f,.48f,d));
 float2 info=interval(v,b);
 float2 grid=center/(p.band.z*float2(stack.get_width(),stack.get_height()));
 float4 a=stack.sample(linearEdge,grid,uint(info.x));
 float4 c=stack.sample(linearEdge,grid,uint(info.x)+1);
 float4 blur=mix(a,c,info.y);
 dst.write(mix(src.read(xy),blur+.5f,smoothstep(.035f,.135f,d)),xy);
}
