// Specialization for 16px coarse centers, 8px fine centers. Compute one fine
// row from the coarse grid and immediately expand to Q7 for the output band.
// The FMA order and coefficients are identical to the two explicit transposes.
inline void stream_rows(const float *c, int cw, int w, int h, int n,
                        uint8_t *y) {
  auto &ops = hb::select_kernels();
  constexpr float a[6] = {77.f / 8192,   -693.f / 8192, 6930.f / 8192,
                          2310.f / 8192, -495.f / 8192, 63.f / 8192};
  bands(n, h, [&](int start, int end) {
    std::unique_ptr<int16_t[]> q(new int16_t[8 * w]);
    auto top = q.get(), bottom = top + 4 * w;
    std::unique_ptr<F[]> work(new F[cw + w / 8 + 2]);
    F *line = work.get(), *knots = line + cw;
    auto make = [&](int r, int16_t *dest) {
      int step = (r & 1) ? -cw : cw;
      const float *p = c + 4 * cw * (r / 2 + ((r & 1) ? 6 : 1));
      for (int j = 0; j < cw; j++) {
        F v = {};
        for (int k = 0; k < 6; k++)
          v = vfmaq_n_f32(v, vld1q_f32(p + 4 * (j + k * step)), a[k]);
        line[j] = v;
      }
      for (int i = 0; i <= w / 16; i++) {
        F lo = {}, hi = {};
        for (int k = 0; k < 6; k++) {
          lo = vfmaq_n_f32(lo, line[i + 1 + k], a[k]);
          hi = vfmaq_n_f32(hi, line[i + 6 - k], a[k]);
        }
        knots[2 * i] = lo;
        knots[2 * i + 1] = hi;
      }
      ops.expand(reinterpret_cast<const float *>(knots), dest, 8, w);
    };
    int r = (start + 4) / 8;
    make(r, top);
    make(r + 1, bottom);
    for (int j = start; j < end; j++) {
      int k = j + 4;
      if (j != start && k % 8 == 0) {
        std::swap(top, bottom);
        make(k / 8 + 1, bottom);
      }
      ops.blend(top, bottom, y + 4 * j * w, 4 * w, (2 * (k % 8) + 1) * 2048);
    }
  });
}
// Compute the common stencil once within the call and fold boundary taps in
// the same order as the generic plan. No persistent caches.
inline Axis same_axis(int n, double variance) {
  int r = std::ceil(4.25 * std::sqrt(variance) / 16);
  std::vector<double> v(2 * r + 1);
  double total = 0;
  for (int i = -r; i <= r; i++) {
    double d = i * 16.;
    total += v[i + r] = std::exp(-.5 * d * d / variance);
  }
  int last = n / 16 + 3;
  Axis out(n / 16 + 8);
  for (int i = 0; i < int(out.size()); i++) {
    auto &row = out[i];
    int j = i - 2;
    row.first = std::clamp(j - r, 0, last);
    row.weights.resize(std::clamp(j + r, 0, last) - row.first + 1);
    for (int k = -r; k <= r; k++)
      row.weights[std::clamp(j + k, 0, last) - row.first] += v[k + r];
    for (auto &f : row.weights)
      f /= total;
  }
  return out;
}
