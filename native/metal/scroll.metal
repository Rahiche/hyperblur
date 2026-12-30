// Exact single-axis transport for a 32-pixel dense reduction grid.
// Input is a full-size RGBA8Unorm texture. See README.md for bindings.
#include <metal_stdlib>
using namespace metal;

// Logical X is the scrolling axis. Swap coordinates only at the texture
// boundary. Each orientation stores totals in its own row-major order.
#ifdef HB_SCROLL_VERTICAL
constant bool scrollVertical = true;
#else
constant bool scrollVertical = false;
#endif
inline uint2 axes(uint2 p) { return scrollVertical ? p.yx : p; }
inline uint2 extent(texture2d<float, access::read> src) {
  return axes(uint2(src.get_width(), src.get_height()));
}
inline uint4 codes(texture2d<float, access::read> src, uint x, uint y) {
  return uint4(src.read(axes(uint2(x, y))) * 255.f + .5f);
}
inline uint4 wholeBlock(texture2d<float, access::read> src, int2 corner,
                        uint lane) {
  uint4 sum = 0;
  int2 hi = int2(extent(src)) - 1;
  for (int j = 0; j < 32; j++) {
    int2 p = corner + int2(axes(uint2(lane, j)));
    sum += codes(src, min(p.x, hi.x), clamp(p.y, 0, hi.y));
  }
  return simd_sum(sum);
}
kernel void slideEdit(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<half, access::write> dst [[texture(1)]],
                      texture2d<float, access::read> old [[texture(2)]],
                      device const uint4 *totals [[buffer(2)]],
                      device uint4 *next [[buffer(4)]],
                      constant int2 &params [[buffer(1)]],
                      uint2 gid [[threadgroup_position_in_grid]],
                      uint lane [[thread_index_in_simdgroup]]) {
  const uint2 tile = axes(gid), size = extent(src);
  int cell = params.y;
  int shift = params.x;
  int prev = int(tile.x) + cell;
  if (prev < 2 || prev >= int(size.x / 32) + 2)
    shift = 0;
  uint key = tile.y * ((size.x + 31) / 32 + 4) + tile.x;
  int2 corner = (int2(tile) - 2) * 32;
  uint y = uint(clamp(corner.y + int(lane), 0, int(size.y) - 1));
  uint4 sum = 0;
  if (corner.x < 0 || corner.x >= int(size.x)) {
    uint x = corner.x < 0 ? 0 : size.x - 1;
    sum = simd_sum(codes(src, x, y) * 32u);
  } else if (!shift || corner.x + 32 > int(size.x)) {
    sum = wholeBlock(src, corner, lane);
  } else {
    int n = abs(shift);
    int entering = corner.x + (shift > 0 ? 32 - n : 0);
    int leaving = corner.x + cell * 32 + (shift > 0 ? 0 : 32 - n);
    int4 diff = 0;
    // Interleave short rows to keep the strip accesses contiguous.
    for (int j = 0; j < n; j++) {
      int idx = scrollVertical ? int(lane) * n + j : j * 32 + int(lane);
      uint row = uint(clamp(corner.y + idx / n, 0, int(size.y) - 1));
      diff += int4(codes(src, entering + idx % n, row)) -
              int4(codes(old, leaving + idx % n, row));
    }
    int4 delta = simd_sum(diff);
    if (lane == 0)
      sum = uint4(int4(totals[uint(int(key) + cell)]) + delta);
  }
  if (lane == 0) {
    next[key] = sum;
    dst.write(half4(float4(sum) / (255.f * 1024.f)), gid);
  }
}

// No previous full-size source. A strip entering one block is the strip
// leaving its neighbor. Store one sum per block. Rebuild the one boundary
// block whose outgoing strip fell outside the frame, plus clamped guards.
kernel void gatherEdit(texture2d<float, access::read> src [[texture(0)]],
                       constant int2 &params [[buffer(1)]],
                       device uint4 *strips [[buffer(3)]],
                       uint2 gid [[threadgroup_position_in_grid]],
                       uint lane [[thread_index_in_simdgroup]]) {
  const uint2 tile = axes(gid), size = extent(src);
  const int step = params.x, n = abs(step);
  const int2 corner = (int2(tile) - 2) * 32;
  uint stride = (size.x + 31) / 32 + 4;
  uint key = tile.y * stride + tile.x;
  if (corner.x < 0 || corner.x >= int(size.x)) {
    uint x = corner.x < 0 ? 0 : size.x - 1;
    uint y = uint(clamp(corner.y + int(lane), 0, int(size.y) - 1));
    uint4 sum = simd_sum(codes(src, x, y) * 32u);
    if (lane == 0)
      strips[key] = sum;
    return;
  }
  if (corner.x + 32 > int(size.x)) {
    uint4 sum = wholeBlock(src, corner, lane);
    if (lane == 0)
      strips[key] = sum;
    return;
  }
  int start = corner.x + (step > 0 ? 32 - n : 0);
  uint4 strip = 0;
  for (int j = 0; j < n; j++) {
    int idx = scrollVertical ? int(lane) * n + j : j * 32 + int(lane);
    uint row = uint(clamp(corner.y + idx / n, 0, int(size.y) - 1));
    strip += codes(src, start + idx % n, row);
  }
  strip = simd_sum(strip);
  if (lane == 0)
    strips[key] = strip;
  if (tile.x == (step > 0 ? 2u : size.x / 32 + 1)) {
    uint4 remainder = 0;
    int width = 32 - n;
    int first = corner.x + (step > 0 ? 0 : n);
    for (int j = 0; j < width; j++) {
      int idx = scrollVertical ? int(lane) * width + j : j * 32 + int(lane);
      uint row = uint(clamp(corner.y + idx / width, 0, int(size.y) - 1));
      remainder += codes(src, first + idx % width, row);
    }
    remainder = simd_sum(remainder);
    if (lane == 0)
      strips[stride * ((size.y + 31) / 32 + 4) + tile.y] = strip + remainder;
  }
}

kernel void applyEdit(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<half, access::write> dst [[texture(1)]],
                      constant int2 &params [[buffer(1)]],
                      device const uint4 *totals [[buffer(2)]],
                      device const uint4 *strips [[buffer(3)]],
                      device uint4 *next [[buffer(4)]],
                      uint2 gid [[thread_position_in_grid]]) {
  const uint2 tile = axes(gid), size = extent(src);
  const int step = params.x;
  uint stride = (size.x + 31) / 32 + 4;
  uint key = tile.y * stride + tile.x;
  uint4 sum = strips[key];
  if (tile.x == (step > 0 ? 2u : size.x / 32 + 1)) {
    sum = strips[stride * ((size.y + 31) / 32 + 4) + tile.y];
  } else if (tile.x >= 2 && tile.x < size.x / 32 + 2) {
    sum += totals[uint(int(key) + params.y)];
    sum -= strips[step > 0 ? key - 1 : key + 1];
  }
  next[key] = sum;
  dst.write(half4(float4(sum) / (255.f * 1024.f)), gid);
}
