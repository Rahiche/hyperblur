// Supplemental check before the last two decisions. Eleven midpoint
// quantiles of a unit normal. Aggregate signed curvature along the band.
// The original test remains the first branch so no existing alert is lost.
__attribute__((noinline)) bool sampleMore(int x, int y, int c) const {
  if (!more)
    return false;
  if (more == 2)
    return true;
  const int sigma = 4 * s;
  constexpr int count = 11;
  constexpr double z[count] = {-1.69062, -1.09680, -.74786, -.47279, -.22988, 0,
                               .22988,   .47279,   .74786,  1.09680, 1.69062};
  for (int axis = 0; axis < 2; axis++) {
    int center = axis ? x : y;
    int stride = axis ? 4 : srcStride, step = axis ? srcStride : 4;
    int last = (axis ? w : h) - 1;
    int end = (axis ? h : w) - 1;
    const Byte *base[count];
    for (int i = 0; i < count; i++)
      base[i] =
          image + c +
          std::clamp(center + int(std::round(sigma * z[i])), 0, last) * stride;
    for (int sign : {-1, 1}) {
      int mid = (axis ? y : x) + sign * 5 * sigma;
      if (mid < -9 || mid > end + 9)
        continue;
      int u = 0, v = 0;
      for (int pos = mid - 9; pos <= mid + 9; pos++) {
        int off = std::clamp(pos, 0, end) * step;
        int t = 0;
        for (int i = 0; i < count; i++)
          t += base[i][off];
        if (pos >= mid - 7 && std::abs(t + u - 2 * v) >= count * 48)
          return true;
        u = v;
        v = t;
      }
    }
  }
  return false;
}
