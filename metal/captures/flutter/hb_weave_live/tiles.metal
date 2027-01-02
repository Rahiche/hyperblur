#include <metal_stdlib>
using namespace metal;

struct Pixel { half4 value [[color(0)]]; };
vertex float4 cover(uint v [[vertex_id]]) {
  return float4(v==1 ? 3.f : -1.f, v==2 ? 3.f : -1.f,0,1);
}

// Repeat the outside pixels of the translated picture in one guard
// tile. A bilinear reconstruction never sees the outer edge of this grid.
uint2 location(int2 p, uint2 size, uint2 shift) {
  uint2 q=uint2(clamp(p-32, int2(0),int2(size)-1))+shift;
  return select(q,q-size,q>=size);
}
fragment Pixel paint(float4 coord [[position]], texture2d<half,access::read> src [[texture(0)]], constant uint2 &shift [[buffer(0)]]){
  return {src.read(location(int2(coord.xy),uint2(src.get_width(),src.get_height()),shift))};
}

kernel void onTile(imageblock<Pixel,imageblock_layout_implicit> pixels,
                   texture2d<half,access::write> grid [[texture(0)]],
                   uint2 cell [[threadgroup_position_in_grid]],
                   ushort lane [[thread_index_in_simdgroup]]) {
  float4 sum=0;
  for(ushort y=0;y<32;y++) sum+=float4(pixels.read(ushort2(lane,y)).value);
  float4 mean=simd_sum(sum)/1024.f;
  if(lane==0) grid.write(half4(mean),cell);
}

kernel void manyOnTile(imageblock<Pixel,imageblock_layout_implicit> pixels,
                       texture2d<half,access::write> grid [[texture(0)]],
                       uint2 cell [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]],
                       threadgroup float4 *rows [[threadgroup(0)]],
                       ushort group [[simdgroup_index_in_threadgroup]]) {
  float4 sum=0;
  for(ushort y=0;y<4;y++) sum+=float4(pixels.read(ushort2(lane,4*group+y)).value);
  sum=simd_sum(sum);
  if(lane==0) rows[group]=sum;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if(group==0) {
    float4 mean=simd_sum(lane<8 ? rows[lane] : float4(0))/1024.f;
    if(lane==0) grid.write(half4(mean),cell);
  }
}

kernel void gather(texture2d<float,access::read> src [[texture(0)]],
                   texture2d<half,access::write> grid [[texture(1)]],
                   uint2 cell [[threadgroup_position_in_grid]],
                   ushort lane [[thread_index_in_simdgroup]]) {
  float4 sum=0;
  for(uint y=0;y<32;y++)sum+=src.read(cell*32+uint2(lane,y));
  sum=simd_sum(sum);
  if(lane==0)grid.write(half4(sum/1024.f),cell);
}

kernel void linearGroup(texture2d<float> src [[texture(0)]],
                        texture2d<half,access::write> grid [[texture(1)]],
                        uint2 cell [[threadgroup_position_in_grid]],
                        ushort lane [[thread_index_in_simdgroup]]) {
  constexpr sampler s(coord::pixel, filter::linear,address::clamp_to_edge);
  float2 p=float2(cell*32+uint2(2*(lane%16)+1,2*(lane/16)+1));
  float4 sum=0;
  for(uint y=0;y<8;y++) sum+=src.sample(s,p+float2(0,4*y));
  sum=simd_sum(sum);
  if(lane==0)grid.write(half4(sum/256.f),cell);
}

kernel void pyramid(texture2d<half> src [[texture(0)]],texture2d<half,access::write> grid [[texture(1)]],uint2 cell [[thread_position_in_grid]]){
  constexpr sampler s(coord::normalized, filter::linear,mip_filter::nearest);
  float2 uv=(float2(cell)+.5f)/float2(grid.get_width(),grid.get_height());
  grid.write(src.sample(s,uv,level(4.f)),cell);
}

inline float4 quartet(texture2d<float> grid, float2 p, float x, float y) {
  constexpr sampler s(coord::pixel,filter::linear,address::clamp_to_edge);
  float2 d(x,y),e(x,-y);
  return grid.sample(s,p+d)+grid.sample(s,p-d)+grid.sample(s,p+e)+grid.sample(s,p-e);
}

// Same sigma-64 corner filter as Flutter. One guard tile suffices
// because every subsequent guard would contain the same clamped value.
inline half4 weaveKnot(texture2d<float> grid, uint2 k) {
  const float a=.34996494f,b=.13158214f,c=.01845292f;
  const float x=.93508527f,y=2.81358792f,z=4.71321341f;
  float2 p=float2(k)+1;
  float4 v=(a*a-c*(b+c))*quartet(grid,p,x,x) +
           a*b*(quartet(grid,p,x,y)+quartet(grid,p,y,x))+
           b*(b+c)*quartet(grid,p,y,y)+
           .5f*c*(quartet(grid,p,x,z)+quartet(grid,p,z,x));
  return half4(v);
}
kernel void corners(texture2d<float> grid [[texture(0)]],
                    texture2d<half,access::write> knots [[texture(1)]],
                    uint2 k [[thread_position_in_grid]]) {
  knots.write(weaveKnot(grid,k),k);
}
fragment half4 expandKnots(float4 pos [[position]], texture2d<half> knots [[texture(0)]]) {
  constexpr sampler s(coord::pixel,filter::linear,address::clamp_to_edge);
  return knots.sample(s,pos.xy/32.f+.5f);
}

// Special case for a producer that is just a translated texture. Map the
// center of each 2x2 footprint into the moving image before sampling it.
// Even dimensions keep the final partial tile aligned. Repeat wraps the
// pan, while clamping the position first replicates the viewport edge.
kernel void inlineLinear(texture2d<float> src [[texture(0)]],
                         texture2d<half,access::write> grid [[texture(1)]],
                         constant uint2 &shift [[buffer(0)]],
                         uint2 cell [[threadgroup_position_in_grid]],
                         ushort lane [[thread_index_in_simdgroup]]) {
  constexpr sampler s(coord::normalized,filter::linear,address::repeat);
  float2 size=float2(src.get_width(),src.get_height());
  float2 p=float2(cell*32+uint2(2*(lane%16)+1,2*(lane/16)+1))-32.f;
  float4 sum=0;
  for(uint y=0;y<8;y++) {
    float2 q=clamp(p+float2(0,4*y),float2(.5f),size-.5f);
    sum+=src.sample(s,(q+float2(shift))/size);
  }
  sum=simd_sum(sum);
  if(lane==0)grid.write(half4(sum/256.f),cell);
}
