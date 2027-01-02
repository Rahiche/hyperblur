// One DCT-V recurrence per axis of the stride-16 representation.
// Horizontal and vertical center for knot i is i-4+3, including guards.
// Orders 1..27 project the existing fit. 101..127 use analytic compensation
// for the normalized sixfold 16-sample box instead of dense fitted taps.
template <int K> void reducedDCT(float *out, int kx, int ky) {
  using V = float64x2_t;
  const auto &mask = masks8[0];
  const int r = mask.center, len = 2 * r + 1;
  const double dc = 1. / len;
  double feed[K], beta[K];
  for (int k = 0; k < K; k++) {
    double t = 2 * M_PI * (k + 1) / len, value = 0;
    if (sharedOrder > 100) {
      double mass = 0;
      for (int j = -5 * sigma; j <= 5 * sigma; j++) {
        double w = std::exp(-.5 * j * j / (sigma * sigma));
        mass += w;
        value += w * std::cos(j * t / spacing);
      }
      value /= mass * std::pow(std::sin(.5 * t) /
                                   (spacing * std::sin(.5 * t / spacing)),
                               6);
    } else {
      for (int j = -r; j <= r; j++)
        value += mask.tap[j + r] * std::cos(t * j);
    }
    feed[k] = value * 2 * dc * std::cos(r * t);
    beta[k] = 2 * std::cos(t);
  }
  auto pass = [&](const float *input, int pitch, int n, int lanes, int count,
                  float *dest) {
    // Lanes run along the other dimension. Transpose as we go.
    for (int j = 0; j < lanes; j++)
      for (int pair = 0; pair < 2; pair++) {
        auto get = [&](int i) {
          return vcvt_f64_f32(vld1_f32(
              input + 4 * (pitch * std::clamp(i, 0, n - 1) + j) + 2 * pair));
        };
        V sum = get(0) * double(len), last = {}, p[K] = {}, q[K] = {};
        for (int i = 1 - r; i < count - 1; i++) {
          V diff = get(i + r) - get(i - r - 1);
          sum += diff;
          V v = sum * dc, d = diff - last;
          last = diff;
#pragma clang loop unroll(full)
          for (int k = 0; k < K; k++) {
            V z = vfmaq_n_f64(vfmaq_n_f64(-q[k], d, feed[k]), p[k], beta[k]);
            q[k] = p[k];
            p[k] = z;
            v += z;
          }
          if (i >= -1)
            vst1_f32(dest + 4 * (j * count + i + 1) + 2 * pair,
                     vcvt_f32_f64(v));
        }
      }
  };
  pass(coarser.data(), py8, nx8, ny8, kx, work.data());
  pass(work.data(), kx, ny8, kx, ky, out);
}
void reduced(float *out, int kx, int ky) {
  switch (sharedOrder % 100) {
#define STEP(N)                                                                \
  case N:                                                                      \
    reducedDCT<N>(out, kx, ky);                                                \
    return;
    STEP(10)
    STEP(11) STEP(12) STEP(13) STEP(14) STEP(16) STEP(20) STEP(27)
#undef STEP
        default : std::abort();
  }
}
