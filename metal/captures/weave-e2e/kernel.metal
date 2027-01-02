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
// Impeller draws the lab's opaque full-coverage quad once per pixel.
// Sample zero is identical across its four MSAA samples. This shortcut
// isn't a general MSAA resolve for partially covered vector shapes.
#ifndef WEAVE_GROUPS
#define WEAVE_GROUPS 4
#endif
constant ushort stripes = WEAVE_GROUPS;
constant ushort rowsPerStripe = 16 / WEAVE_GROUPS;
kernel void reducePass(imageblock<Pixel,imageblock_layout_implicit> pixels,
                       texture2d<half,access::write> halves [[texture(0)]],
                       constant uint2 &size [[buffer(0)]],
                       uint2 tile [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]],
                       ushort group [[simdgroup_index_in_threadgroup]]) {
  uint nx=size.x/32;
  if (tile.x>=nx) return; // one unused marker column
  ushort last=ushort(min(15u,size.y-1-16*tile.y));
  float4 col=0;
  for (ushort y=0;y<rowsPerStripe;y++) {
    col+=float4(pixels.read(ushort2(lane,min(ushort(group*rowsPerStripe+y),last))).value);
  }
  uint2 dst=uint2(tile.x+1,(tile.y+2)*stripes+group);
  float4 mean=simd_sum(col)*(stripes/512.f);
  bool left=tile.x==0 && lane==0;
  bool right=tile.x+1==nx && lane==31;
  if(lane==0) halves.write(half4(mean),dst);
  if(left || right) halves.write(half4(col*(stripes/16.f)),uint2(left?0u:nx+1,dst.y));
  bool top=tile.y==0 && group==0;
  if(top || (tile.y==(size.y-1)/16 && group==stripes-1)) {
    half4 pixel=pixels.read(ushort2(lane,top?ushort(0):last)).value;
    half4 edge=half4(simd_sum(float4(pixel))/32.f);
    uint begin=top?0:dst.y+1;
    uint end=top?2*stripes:halves.get_height();
    for(uint y=begin;y<end;y++){
      if(lane==0) halves.write(edge,uint2(dst.x,y));
      if(left || right) halves.write(pixel,uint2(left?0u:nx+1,y));
    }
  }
}

// Join the stripes of two 32x16 tiles per 32x32 Weave cell, including clamped guards.
kernel void pairRows(texture2d<half,access::read> halves [[texture(0)]],
                     texture2d<half,access::write> cells [[texture(1)]],
                     uint2 p [[thread_position_in_grid]]) {
  float4 sum=0;
  for(uint i=0;i<2*stripes;i++) {
    sum+=float4(halves.read(uint2(p.x,2*stripes*p.y+i)));
  }
  cells.write(half4(sum/(2.f*stripes)),p);
}

// One workgroup owns one 32x32 output square. Share four filtered
// coefficients across all 1024 pixels without materializing a knot grid.
kernel void writeBlock(texture2d<float> grid [[texture(0)]],
                       texture2d<half,access::write> dst [[texture(1)]],
                       uint2 block [[threadgroup_position_in_grid]],
                       ushort2 tid [[thread_position_in_threadgroup]],
                       ushort lane [[thread_index_in_threadgroup]]) {
  threadgroup half4 corner[4];
  if (lane<4) corner[lane]=weaveKnot(grid,block+uint2(lane%2,lane/2));
  threadgroup_barrier(mem_flags::mem_threadgroup);
  float x=(tid.x+.5f)/32.f;
  float4 a=mix(float4(corner[0]),float4(corner[1]),x);
  float4 b=mix(float4(corner[2]),float4(corner[3]),x);
  for(uint y=tid.y;y<32;y+=8) {
    uint2 p=block*32+uint2(tid.x,y);
    if (p.y<dst.get_height()) dst.write(half4(mix(a,b,(y+.5f)/32.f)),p);
  }
}

// Scatter column sums to the two adjacent knots. Each tile writes only
// its own contributions. The join reads its neighbors without atomics.
inline void splitStripe(texture2d<half, access::write> partials, float4 value,
                        uint2 dst, ushort lane, uint nx) {
  float x=(lane+.5f)/32.f;
  float4 l=simd_sum(value*((1.f-x)/32.f));
  float4 r=simd_sum(value*(x/32.f));
  if (lane==0) {
    partials.write(half4(l),dst);
    partials.write(half4(r),dst+uint2(1,0));
    if (dst.x==1) partials.write(half4(value),uint2(0,dst.y));
  }
  if (lane==31 && dst.x==2*nx-1)
    partials.write(half4(value),uint2(2*nx+1,dst.y));
}

kernel void reduceTent(imageblock<Pixel,imageblock_layout_implicit> pixels,
                       texture2d<half,access::write> partials [[texture(0)]],
                       constant uint2 &size [[buffer(0)]],
                       uint2 tile [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]],
                       ushort group [[simdgroup_index_in_threadgroup]]) {
  uint nx=size.x/32;
  ushort last=ushort(min(15u,size.y-1-16*tile.y));
  float4 col=0;
  for(ushort i=0;i<rowsPerStripe;i++) {
    ushort y=min(ushort(group*rowsPerStripe+i),last);
    col+=float4(pixels.read(ushort2(lane,y)).value);
  }
  uint2 dst=uint2(2*tile.x+1,(tile.y+2)*stripes+group);
  splitStripe(partials,col*(stripes/16.f),dst,lane,nx);
  bool top=tile.y==0 && group==0;
  if (top || (tile.y==(size.y-1)/16 && group==stripes-1)) {
    float4 pixel=float4(pixels.read(ushort2(lane,top?ushort(0):last)).value);
    uint begin=top?0:dst.y+1;
    uint end=top?2*stripes:partials.get_height();
    for(uint y=begin;y<end;y++) splitStripe(partials,pixel,uint2(dst.x,y),lane,nx);
  }
}

// Vertical tent at stripe centers, with one replicated guard knot on
// every side. At four SIMD groups a stripe is four pixels tall.
kernel void joinTent(texture2d<float,access::read> partials [[texture(0)]],
                     texture2d<half,access::write> nodes [[texture(1)]],
                     uint2 p [[thread_position_in_grid]]) {
  uint lastX=nodes.get_width()-1, lastY=nodes.get_height()-1;
  uint x=2*(clamp(p.x,1u,lastX-1)-1);
  uint y=2*stripes*(clamp(p.y,1u,lastY-1)-1);
  bool guardX=p.x==0 || p.x==lastX;
  if (p.y==lastY) y=partials.get_height()-1;
  float4 sum=0;
  for(uint j=0;j<4*stripes;j++) {
    uint row=(p.y==0 || p.y==lastY) ? y : y+j;
    float4 v;
    if(guardX) {
      v=partials.read(uint2(p.x==0?0:partials.get_width()-1,row));
    } else {
      float4 a=partials.read(uint2(x,row));
      float4 b=partials.read(uint2(x+1,row));
      v=(p.x==1?.5f*a:a)+(p.x==lastX-1?.5f*b:b);
    }
    float t=(j+.5f)/(2.f*stripes)-1.f;
    sum+=v*((1.f-abs(t))/(2.f*stripes));
  }
  nodes.write(half4(sum),p);
}

// Both deposition and linear reconstruction contribute a variance of
// 1/6 cell^2. Pair adjacent weights of a Gaussian with variance 4-1/3.
kernel void smoothTent(texture2d<float> grid [[texture(0)]],
                       texture2d<half,access::write> dst [[texture(1)]],
                       constant uint &snap [[buffer(0)]],
                       uint2 k [[thread_position_in_grid]]) {
  constexpr sampler s(coord::pixel,filter::linear,address::clamp_to_edge);
  const float offsets[]={-5.1824245f,-3.2779708f,-1.3991297f,0,1.3991297f,3.2779708f,5.1824245f};
  const float weights[]={.008432395f,.084621314f,.30271343f,.20846573f,.30271343f,.084621314f,.008432395f};
  float4 sum=0;
  for(ushort j=0;j<7;j++) {
    float4 line=0;
    for(ushort i=0;i<7;i++)
      line+=weights[i]*grid.sample(s,float2(k)+1.5f+float2(offsets[i],offsets[j]));
    sum+=weights[j]*line;
  }
  // Optionally stabilize the coefficients on a uniform grid even on
  // a wider live surface. An even interval count preserves 0.5.
  half4 v=half4(sum);
  if (snap) v=half4(rint(float4(v)*float(snap))/float(snap));
  dst.write(v,k);
}
