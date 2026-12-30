// Integer-pixel motion in two dimensions with bounded independent damage.
// Grid layout is physical row-major with two clamped guards per side.
// See README.md for the initialization and invalidation contract.
#include <metal_stdlib>
using namespace metal;

struct Transport {
  int2 shift; // new(p) = old(p + shift) outside damage
  int2 cell;  // round(shift / 32) on each axis
  uint limit; // zero for exact, 8 for a nominal two-code allowance
  uint reset;
};
struct Fragments {
  uint4 x, y, corner, main;
};
struct HBCell {
  uint4 total;
  uint error;
};

inline uint4 hbCodes(texture2d<float, access::read> src, int2 p) {
  return uint4(src.read(uint2(p)) * 255.f + .5f);
}
inline uint4 hbRect(texture2d<float, access::read> src, int2 p, int2 size,
                    int lane) {
  uint4 value = 0;
  // Put one lane on each long-axis coordinate of narrow strips.
  if (size.y >= 24 && size.x <= 8) {
    if (lane < size.y)
      for (int j = 0; j < size.x; j++)
        value += hbCodes(src, p + int2(j, lane));
  } else if (size.x >= 24 && size.y <= 8) {
    if (lane < size.x)
      for (int j = 0; j < size.y; j++)
        value += hbCodes(src, p + int2(lane, j));
  } else {
    for (int j = lane; j < size.x * size.y; j += 32)
      value += hbCodes(src, p + int2(j % size.x, j / size.x));
  }
  return simd_sum(value);
}
inline uint4 hbBlock(texture2d<float, access::read> src, int2 p, int lane) {
  int2 hi = int2(src.get_width(), src.get_height()) - 1;
  if (p.x >= hi.x || p.x + 31 <= 0)
    return 32u * simd_sum(hbCodes(src, clamp(p + int2(0, lane), int2(0), hi)));
  if (p.y >= hi.y || p.y + 31 <= 0)
    return 32u * simd_sum(hbCodes(src, clamp(p + int2(lane, 0), int2(0), hi)));
  uint4 sum = 0;
  for (int i = 0; i < 32; i++)
    sum += hbCodes(src, clamp(p + int2(lane, i), int2(0), hi));
  return simd_sum(sum);
}
inline bool hbCore(int2 p, int2 extent) {
  return all(p >= 0) && all(p + 32 <= extent);
}

// Each current tile contains the main fragment and three entering
// rectangles. The latter are used a second time by adjacent tiles.
kernel void hbSplit(texture2d<float, access::read> src [[texture(0)]],
                    constant Transport &args [[buffer(1)]],
                    device const HBCell *old [[buffer(2)]],
                    device Fragments *parts [[buffer(3)]],
                    device HBCell *next [[buffer(4)]],
                    device const uint2 *damage [[buffer(5)]],
                    uint2 tile [[threadgroup_position_in_grid]],
                    uint lane [[thread_index_in_simdgroup]]) {
  const int2 dims = int2(src.get_width(), src.get_height());
  const int2 core = dims / 32 * 32;
  const int stride = (dims.x + 31) / 32 + 4;
  const int k = tile.y * stride + tile.x;
  const int2 p = (int2(tile) - 2) * 32;
  Fragments f = {};
  uint debt = 0;
  if (!hbCore(p, core)) {
    f.main = hbBlock(src, p, lane);
  } else {
    int2 r = args.shift - args.cell * 32;
    int2 n = int2(abs(r)), m = 32 - n;
    int2 a = p + max(-r, int2(0)), b = p + select(int2(0), m, r > 0);
    f.x = hbRect(src, int2(b.x, a.y), int2(n.x, m.y), lane);
    f.y = hbRect(src, int2(a.x, b.y), int2(m.x, n.y), lane);
    f.corner = hbRect(src, b, n, lane);
    int2 prev = p + args.cell * 32;
    bool reuse = !args.reset && hbCore(prev, core) && hbCore(p - r, core);
    if (reuse) {
      int j = k + args.cell.y * stride + args.cell.x;
      debt = old[j].error + damage[j].x;
      reuse = debt <= args.limit;
    }
    if (!reuse) {
      f.main = hbRect(src, a, m, lane);
      debt = 0;
    } else {
      // Sentinel outside [0,255*1024]. Do not use color as a validity bit.
      f.main = uint4(0xffffffffu);
    }
  }
  if (lane == 0) {
    parts[k] = f;
    next[k].error = debt;
  }
}

kernel void hbJoin(texture2d<half, access::write> dst [[texture(1)]],
                   constant Transport &args [[buffer(1)]],
                   device const HBCell *old [[buffer(2)]],
                   device const Fragments *parts [[buffer(3)]],
                   device HBCell *next [[buffer(4)]],
                   uint2 tile [[thread_position_in_grid]]) {
  int stride = dst.get_width(), k = tile.y * stride + tile.x;
  Fragments f = parts[k];
  uint4 main = f.main;
  if (main.x == 0xffffffffu) {
    int2 r = args.shift - args.cell * 32;
    int dx = (r.x > 0) - (r.x < 0), dy = stride * ((r.y > 0) - (r.y < 0));
    int j = k + args.cell.x + stride * args.cell.y;
    int4 residual = int4(old[j].total) - int4(parts[k - dx].x) -
                    int4(parts[k - dy].y) - int4(parts[k - dx - dy].corner);
    int2 m = 32 - int2(abs(r));
    main = uint4(clamp(residual, int4(0), int4(255 * m.x * m.y)));
  }
  uint4 sum = main + f.x + f.y + f.corner;
  next[k].total = sum;
  dst.write(half4(float4(sum) / (255.f * 1024)), tile);
}

// Matched two-image control. For one known damaged pixel the control
// corrects directly from both source textures instead of rebuilding.
kernel void hbPair(texture2d<float, access::read> src [[texture(0)]],
                   texture2d<half, access::write> dst [[texture(1)]],
                   texture2d<float, access::read> prior [[texture(2)]],
                   constant Transport &args [[buffer(1)]],
                   device const HBCell *old [[buffer(2)]],
                   device HBCell *next [[buffer(4)]],
                   device const uint2 *damage [[buffer(5)]],
                   uint2 tile [[threadgroup_position_in_grid]],
                   uint lane [[thread_index_in_simdgroup]]) {
  const int stride = dst.get_width(), k = tile.y * stride + tile.x;
  const int2 size = int2(src.get_width(), src.get_height());
  const int2 p = (int2(tile) - 2) * 32, prev = p + args.cell * 32;
  const int2 r = args.shift - args.cell * 32;
  const int j = k + args.cell.x + args.cell.y * stride;
  uint4 sum;
  if (args.reset || !hbCore(p, size) || !hbCore(prev, size) ||
      damage[j].x > 1) {
    sum = hbBlock(src, p, lane);
  } else {
    int2 n = int2(abs(r)), m = 32 - n;
    int2 inc = p + select(int2(0), m, r > 0),
         out = prev + select(int2(0), m, r < 0);
    int ax = p.x + max(-r.x, 0), bx = prev.x + max(r.x, 0);
    uint4 incoming = hbRect(src, int2(inc.x, p.y), int2(n.x, 32), lane) +
                     hbRect(src, int2(ax, inc.y), int2(m.x, n.y), lane);
    uint4 leaving = hbRect(prior, int2(out.x, prev.y), int2(n.x, 32), lane) +
                    hbRect(prior, int2(bx, out.y), int2(m.x, n.y), lane);
    sum = old[j].total + incoming - leaving;
    if (lane == 0 && damage[j].x == 1) {
      int i = damage[j].y;
      int2 q = prev + int2(i % 32, i / 32);
      int2 now = q - args.shift;
      if (all(now >= p) && all(now < p + 32))
        sum += hbCodes(src, now) - hbCodes(prior, q);
    }
  }
  if (lane == 0) {
    next[k].total = sum;
    next[k].error = 0;
    dst.write(half4(float4(sum) / (255.f * 1024)), tile);
  }
}
