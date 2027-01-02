// Bit-preserving Q7 blend for eight adjacent rows. One pair of loads feeds
// all eight outputs. The first and last partial stripes use the regular path.
inline void stripe(const int16_t *a, const int16_t *b, uint8_t *row,
                   int bytes) {
  for (int j = 0; j < bytes; j += 16) {
    auto l = vld1q_s16(a + j), r = vld1q_s16(a + j + 8);
    auto dl = vsubq_s16(vld1q_s16(b + j), l),
         dr = vsubq_s16(vld1q_s16(b + j + 8), r);
#pragma clang loop unroll(full)
    for (int k = 0; k < 8; k++) {
      auto c = vdupq_n_s16((k * 2 + 1) * 2048);
      auto i = vreinterpretq_u16_s16(vqrdmlahq_s16(l, dl, c));
      auto m = vreinterpretq_u16_s16(vqrdmlahq_s16(r, dr, c));
      vst1q_u8(row + k * bytes + j,
               vrshrn_high_n_u16(vrshrn_n_u16(i, 7), m, 7));
    }
  }
}
