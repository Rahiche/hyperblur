// Triangle assignment onto a grid of spacing four. Weights for a source
// between two centers are (7,1), (5,3), (3,5), (1,7), in eighths.
// First moment is exact for every source phase. Max column sum = 8160.
inline void tent4(const uint8_t *x, int w, int h, int j, F *row) {
  const uint8_t *p[8];
  for (int k = 0; k < 8; k++)
    p[k] = x + 4 * w * std::clamp(4 * j - 2 + k, 0, h - 1);
  auto column = [&](int i) {
    uint16x8_t a = vaddl_u8(vld1_u8(p[0] + 4 * i), vld1_u8(p[7] + 4 * i));
    auto b = vaddl_u8(vld1_u8(p[1] + 4 * i), vld1_u8(p[6] + 4 * i));
    auto c = vaddl_u8(vld1_u8(p[2] + 4 * i), vld1_u8(p[5] + 4 * i));
    auto d = vaddl_u8(vld1_u8(p[3] + 4 * i), vld1_u8(p[4] + 4 * i));
    return vmlaq_n_u16(vmlaq_n_u16(vmlaq_n_u16(a, b, 3), c, 5), d, 7);
  };
  auto center = column(0);
  auto left = vcombine_u16(vget_low_u16(center), vget_low_u16(center));
  row[-1] = vcvtq_f32_u32(vmovl_u16(vget_low_u16(center))) * (1.f / 32);
  for (int i = 0; i < w; i += 4) {
    auto mid = column(i + 2);
    auto right = i + 4 == w
                     ? vcombine_u16(vget_high_u16(mid), vget_high_u16(mid))
                     : column(i + 4);
    auto a = vadd_u16(vget_low_u16(left), vget_high_u16(right));
    auto b = vadd_u16(vget_high_u16(left), vget_low_u16(right));
    auto c = vadd_u16(vget_low_u16(center), vget_high_u16(mid));
    auto d = vadd_u16(vget_high_u16(center), vget_low_u16(mid));
    auto dot =
        vmlal_n_u16(vmlal_n_u16(vmlal_n_u16(vmovl_u16(a), b, 3), c, 5), d, 7);
    row[i / 4] = vcvtq_f32_u32(dot) * (1.f / 1024);
    left = mid;
    center = right;
  }
  row[w / 4] = vcvtq_f32_u32(vmovl_u16(vget_high_u16(center))) * (1.f / 32);
}
// The same principle at stride 2. Sum of each column <= 2040.
inline void tent2(const uint8_t *x, int w, int h, int j, F *row) {
  const uint8_t *p[4];
  for (int k = 0; k < 4; k++)
    p[k] = x + 4 * w * std::clamp(2 * j - 1 + k, 0, h - 1);
  auto column = [&](int i) {
    auto a = vaddl_u8(vld1_u8(p[0] + 4 * i), vld1_u8(p[3] + 4 * i));
    auto b = vaddl_u8(vld1_u8(p[1] + 4 * i), vld1_u8(p[2] + 4 * i));
    return vmlaq_n_u16(a, b, 3);
  };
  auto center = column(0);
  auto prev = vget_low_u16(center);
  row[-1] = vcvtq_f32_u32(vmovl_u16(prev)) * .125f;
  for (int i = 0; i < w; i += 2) {
    auto next = i + 2 == w
                    ? vcombine_u16(vget_high_u16(center), vget_high_u16(center))
                    : column(i + 2);
    auto edge = prev + vget_low_u16(next);
    auto mid = vget_low_u16(center) + vget_high_u16(center);
    row[i / 2] =
        vcvtq_f32_u32(vmovl_u16(vmla_n_u16(edge, mid, 3))) * (1.f / 64);
    prev = vget_high_u16(center);
    center = next;
  }
  row[w / 2] = vcvtq_f32_u32(vmovl_u16(prev)) * .125f;
}
