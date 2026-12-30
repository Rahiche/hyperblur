// Requires transport.metal. One 32-lane SIMD group per guarded 32x32
// tile. First dispatch shift zero. On subsequent frames give cumulative
// displacement from that anchor, including the sign. The application
// must reset before moving on a second axis, or reversing within a run.
struct Pan {
  int shift;
  int vertical;
  int mode; // 0 exact per-line, 1 snap, 2 linear, 3 midpoint
};

inline uint4 prefix8(uint4 z, uint d, int mode) {
  // Eight times the estimated prefix, z is an exact sum over 64 pixels.
  if (mode == 2)
    return d * z;
  if (mode == 1)
    return d < 4 ? uint4(0) : 8 * z;
  uint4 lo = z - min(z, uint4((8 - d) * 8 * 255));
  uint4 hi = min(z, uint4(d * 8 * 255));
  return 4 * (lo + hi);
}

kernel void hbPan(texture2d<float, access::read> src [[texture(0)]],
                  texture2d<half, access::write> dst [[texture(1)]],
                  constant Pan &args [[buffer(1)]],
                  device ushort4 *history [[buffer(2)]],
                  uint2 tile [[threadgroup_position_in_grid]],
                  uint lane [[thread_index_in_simdgroup]]) {
  const bool vert = args.vertical != 0;
  const int2 size = int2(src.get_width(), src.get_height());
  const int2 p = (int2(tile) - 2) * 32;
  const int2 axis = vert ? int2(0, 1) : int2(1, 0);
  const int2 t = vert ? p.yx : p;
  const int width = (vert ? size.y : size.x) / 32 * 32;
  const int base = t.y / 32 * width + t.x;
  const int shift = args.shift;
  uint4 sum8 = 0;
  if (!hbCore(p, size) || t.x + shift < 0 || t.x + 32 + shift > width) {
    sum8 = 8 * hbBlock(src, p, lane);
  } else if (shift == 0) {
    // A refresh constructs the history and the complete grid in one pass.
    uint4 line = 0;
    for (int y = 0; y < 4; y++) {
      uint4 segment = 0;
      for (int j = 0; j < 8; j++)
        segment += hbCodes(src, p + axis * int(lane) + axis.yx * (8 * y + j));
      line += segment;
      if (args.mode != 0) {
        segment += simd_shuffle_xor(segment, 1);
        segment += simd_shuffle_xor(segment, 2);
        segment += simd_shuffle_xor(segment, 4);
        if ((lane & 7) == 0)
          history[(base / 8 + int(lane / 8)) * 4 + y] = ushort4(segment);
      }
    }
    if (args.mode == 0)
      history[base + int(lane)] = ushort4(line);
    sum8 = 8 * simd_sum(line);
  } else if (args.mode == 0) {
    sum8 = 8 * simd_sum(uint4(history[base + shift + int(lane)]));
  } else {
    int start = (base + shift) / 8;
    uint d = uint((base + shift) % 8);
    // Four full 8x8 cells along motion, with a shared boundary exchange.
    if (lane < 16) {
      int k = start * 4 + int(lane);
      uint4 z = uint4(history[k]);
      sum8 = 8 * z;
      if (lane < 4 && d)
        sum8 = sum8 - prefix8(z, d, args.mode) +
               prefix8(uint4(history[k + 16]), d, args.mode);
    }
    sum8 = simd_sum(sum8);
  }
  if (!lane)
    dst.write(half4(float4(sum8) / (8.f * 255 * 1024)), tile);
}
