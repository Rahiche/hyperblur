// Injected into a scratch copy of hb::Experiment. No changes to decide.h.
// Build every grid used by mode 55. Skip dense knot prediction for external
// screens.
public:
void beginExternal(const Byte *src) {
  image = src;
  srcStride = 4 * w;
  srcBudget = w * h / 32768 + 8;
  directCount = trueCount = edgeDirect = edgeQueries = warnings = 0;
  denseEdge = false;
  dual->reduce(src, srcStride);
  dual->cascade(dual->temp.data(), dual->px8);
  dual->splitGrids();
  dual->coherence(contrast);
  gate = dual->anyRisk ? 17 : 5;
  budget = w * h / 192 + 160;
}
int active() const {
  return budget > 0 && edgeQueries < w * h / 384 + 160 &&
         directCount < w * h / 384 + 160;
}
double limit(double forced) const {
  return forced > 0 ? forced : gate / 65536.;
}
// A positive width replaces just the test on the external prediction.
// Supply a half to mark a nominated point as admitted. Subsequent margins,
// risk, intermediate checks, strip evaluations and density caps do not change.
void nominate(Byte *row, int col, int y, double centered, double forced) {
  fix(row, col, y, forced > 0 ? .5f : float(centered));
}
template <typename T>
void consume(const T *raw, int pitch, int plane, Byte *dst, double forced) {
  float scale = std::is_same_v<T, float> ? 255.f : 255.f / 16384;
  const auto cut = vdupq_n_f32(.5f - float(limit(forced)));
  for (int y = 0; y < h; ++y) {
    auto row = dst + 4 * w * y;
    int x = 0;
    for (; x + 7 < w; x += 8) {
      F v[3][2];
      uint8x8x4_t pack;
      uint32x4_t mask = {};
      for (int c = 0; c < 3; c++) {
        const T *p = raw + c * plane + y * pitch + x;
        uint16x4_t lo[2];
        for (int j = 0; j < 2; j++) {
          F u;
          if constexpr (std::is_same_v<T, float>)
            u = vld1q_f32(p + 4 * j);
          else
            u = vcvtq_f32_s32(vmovl_s16(vld1_s16(p + 4 * j)));
          auto value = u * scale;
          auto z = value - vdupq_n_f32(128);
          v[c][j] = z;
          mask = vorrq_u32(mask, vcgeq_f32(vabdq_f32(z, vrndnq_f32(z)), cut));
          lo[j] = vqmovn_u32(vcvtq_u32_f32(value + vdupq_n_f32(.5f)));
        }
        pack.val[c] = vqmovn_u16(vcombine_u16(lo[0], lo[1]));
      }
      pack.val[3] = vdup_n_u8(255);
      vst4_u8(row + x * 4, pack);
      if (vmaxvq_u32(mask)) {
        for (int c = 0; c < 3; c++)
          for (int j = 0; j < 8; j++) {
            auto z = v[c][j / 4][j % 4];
            if (std::abs(z - std::round(z)) >= .5 - limit(forced))
              nominate(row, 4 * (x + j) + c, y, z, forced);
          }
        if (!active())
          return;
      }
    }
    for (; x < w; x++) {
      for (int c = 0; c < 3; c++) {
        float value = raw[c * plane + y * pitch + x] * scale, z = value - 128.f;
        row[4 * x + c] = Byte(std::clamp(value + .5f, 0.f, 255.f));
        if (std::abs(z - std::round(z)) >= .5 - limit(forced))
          nominate(row, 4 * x + c, y, z, forced);
      }
      row[4 * x + 3] = 255;
    }
  }
}
void liftFirst(int count) { budget += count; }
