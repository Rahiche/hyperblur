// A coarse sample lies at (i+1/2)*2u. The two finer samples are a
// quarter of the coarse spacing before and after that sample.
inline void subdivide(const float *input, int pitchIn, int lanes, int cells,
                      float *dest, int pitchOut) {
  // Fifth-degree Lagrange coefficients on -2..3 for phase 1/4.
  constexpr float a[6] = {77.f / 8192,   -693.f / 8192, 6930.f / 8192,
                          2310.f / 8192, -495.f / 8192, 63.f / 8192};
  for (int i = -1; i <= cells; i++) {
    for (int k = 0; k < lanes; k++) {
      F v[7];
      for (int j = 0; j < 7; j++)
        v[j] = vld1q_f32(input + 4 * ((i + j + 1) * pitchIn + k));
      F left = {}, right = {};
      for (int j = 0; j < 6; j++) {
        left = vfmaq_n_f32(left, v[5 - j], a[j]);
        right = vfmaq_n_f32(right, v[j + 1], a[j]);
      }
      float *row = dest + k * pitchOut * 4;
      if (i >= 0)
        vst1q_f32(row + (2 * i + 1) * 4, left);
      if (i < cells)
        vst1q_f32(row + (2 * i + 2) * 4, right);
    }
  }
}
