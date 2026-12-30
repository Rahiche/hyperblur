#include "atlas.metal"

// One 32-lane SIMD group per tile, matching the dense reference's sums.
inline half4 averageTile(texture2d<half> src, int2 tile, uint lane) {
  float2 base = float2((tile - 2) * 32 + int2((lane & 3) * 8, (lane >> 2) * 4));
  half4 value = 0;
#pragma unroll
  for (int j = 1; j <= 3; j += 2) {
#pragma unroll
    for (int i = 1; i <= 7; i += 2)
      value += src.sample(linPixSampler, base + float2(i, j));
  }
  return simd_sum(value * .125h) / 32.h;
}

kernel void reduceEdit(texture2d<half> src [[texture(0)]],
                       texture2d<half, access::write> dst [[texture(1)]],
                       constant int2 &origin [[buffer(1)]],
                       uint2 group [[threadgroup_position_in_grid]],
                       uint lane [[thread_index_in_simdgroup]]) {
  uint2 tile = group + uint2(origin);
  half4 value = averageTile(src, int2(tile), lane);
  if (lane == 0)
    dst.write(value, tile);
}

// A horizontal pan by whole cells preserves all interior block averages.
// Only the new strip and the guard columns depend on fresh pixels.
kernel void rollGrid(texture2d<half, access::read> old [[texture(0)]],
                     texture2d<half, access::write> dst [[texture(1)]],
                     constant int2 &shift [[buffer(1)]],
                     uint2 p [[thread_position_in_grid]]) {
  int x = int(p.x) + shift.x;
  if (x >= 2 && x < int(old.get_width()) - 2)
    dst.write(old.read(uint2(x, p.y)), p);
}

kernel void localH(texture2d<half> input [[texture(0)]],
                   texture3d<half, access::write> output [[texture(1)]],
                   constant Bank &b [[buffer(0)]],
                   constant int2 &origin [[buffer(1)]],
                   uint3 gid [[thread_position_in_grid]]) {
  uint3 p = gid + uint3(uint2(origin), 0);
  float2 pos =
      (float2(p.xy) + .5f) / float2(input.get_width(), input.get_height());
  float4 sum = 0;
#pragma unroll
  for (int i = 0; i < 12; i++) {
    float2 t = b.taps[p.z][i];
    sum += float4(input.sample(linSampler,
                               pos + float2(t.x / input.get_width(), 0))) *
           t.y;
  }
  output.write(half4(sum), p);
}

kernel void localV(texture3d<half> input [[texture(0)]],
                   texture3d<half, access::write> output [[texture(1)]],
                   constant Bank &b [[buffer(0)]],
                   constant int2 &origin [[buffer(1)]],
                   uint3 gid [[thread_position_in_grid]]) {
  uint3 p = gid + uint3(uint2(origin), 0);
  float3 pos = (float3(p) + .5f) /
               float3(input.get_width(), input.get_height(), input.get_depth());
  float4 sum = 0;
#pragma unroll
  for (int i = 0; i < 12; i++) {
    float2 t = b.taps[p.z][i];
    sum += float4(input.sample(linSampler,
                               pos + float3(0, t.x / input.get_height(), 0))) *
           t.y;
  }
  output.write(half4(sum), p);
}

kernel void localDraw(texture3d<half> input [[texture(0)]],
                      texture2d<half, access::write> output [[texture(1)]],
                      texture2d<uint, access::read> radii [[texture(2)]],
                      constant Bank &b [[buffer(0)]],
                      constant int2 &origin [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
  uint2 p = gid + uint2(origin);
  float2 xy = ((float2(p) + .5f) / 32 + 2) /
              float2(input.get_width(), input.get_height());
  output.write(input.sample(linSampler, float3(xy, b.slice[radii.read(p).x])),
               p);
}

// For ONE known interior tile, reduce and apply its separable response in
// one dispatch. Every write is relative to an immutable anchor. Each SIMD
// group repeats the reduction to avoid a global barrier between groups.
kernel void rankEdit(texture2d<half> src [[texture(0)]],
                     texture3d<half, access::write> dst [[texture(1)]],
                     texture2d<half, access::read> grid [[texture(2)]],
                     texture3d<half, access::read> anchor [[texture(3)]],
                     constant float *taps [[buffer(0)]],
                     constant int2 &origin [[buffer(1)]],
                     constant uint &radius [[buffer(2)]],
                     uint i [[thread_position_in_grid]],
                     uint lane [[thread_index_in_simdgroup]]) {
  float4 delta =
      float4(averageTile(src, origin, lane)) - float4(grid.read(uint2(origin)));
  uint d = 2 * radius + 1, z = i / (d * d);
  if (z >= 5)
    return;
  int2 r = int2(i % d, (i / d) % d) - int(radius);
  uint3 p = uint3(uint2(origin + r), z);
  float gain = taps[12 * z + abs(r.x)] * taps[12 * z + abs(r.y)];
  dst.write(half4(float4(anchor.read(p)) + gain * delta), p);
}

#include "../../native/metal/scroll.metal"
