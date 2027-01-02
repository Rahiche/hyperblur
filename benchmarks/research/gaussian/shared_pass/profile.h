// Operate on the existing lossless first level. Its sample centers are
// four pixels apart and the 19 source taps overlap. An uninterrupted
// transverse mean sees signal between any fixed point samples.
__attribute__((noinline)) bool localProfile(int x, int y, int c,
                                            int threshold) const {
  int half = sigma / 4;
  const int32_t *plane = integer.data.get() + c * integer.n;
  for (int axis = 0; axis < 2; axis++) {
    int a = guard + ((axis ? x : y) + 2) / 4;
    int stride = axis ? py : 1, step = axis ? 1 : py;
    int lo = std::max(0, a - half),
        hi = std::min((axis ? nx : ny) - 1, a + half);
    int end = (axis ? ny : nx) - 1;
    int start = guard + ((axis ? y : x) + 2) / 4;
    auto p = plane + lo * stride;
    for (int side : {-1, 1}) {
      int center = start + side * 5 * half;
      if (center < -2 || center > end + 2)
        continue;
      int64_t u = 0, v = 0;
      for (int pos = center - 3; pos <= center + 3; pos++) {
        auto q = p + std::clamp(pos, 0, end) * step;
        int64_t t = 0;
        for (int j = 0; j <= hi - lo; j++)
          t += int64_t(q[j * stride]);
        if (pos >= center - 1 && std::abs(t + u - 2 * v) >= int64_t(threshold) *
                                                                (hi - lo + 1) *
                                                                (1 << 24))
          return true;
        u = v;
        v = t;
      }
    }
  }
  return false;
}
