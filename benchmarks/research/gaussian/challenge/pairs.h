// Apply the mirrored interpolation filters jointly. Each output pair
// reuses the same four sums and four differences of the input knots.
std::array<std::array<float, 8>, 24> eo{};
void mirror() {
    for (int k = 0; k < s; k++)
        for (int i = 0; i < 4; i++) {
            eo[k][i] = .5f * (table[k][i] + table[k][7 - i]);
            eo[k][4 + i] = .5f * (table[k][i] - table[k][7 - i]);
        }
}
template <bool centered>
__attribute__((always_inline)) inline void compute(const float *row, int pitch, int x, F *v) {
    F sum[4], dif[4];
    for (int j = 0; j < 4; ++j) {
        F a = vld1q_f32(row + j * pitch + x), b = vld1q_f32(row + (7 - j) * pitch + x);
        sum[j] = a + b;
        dif[j] = a - b;
    }
    F mid = sum[3] * .5f;
    if constexpr (centered)
        for (int i = 0; i < 3; i++)
            sum[i] -= sum[3];

    v[0] = vld1q_f32(row + 3 * pitch + x);
#pragma clang loop unroll(full)
    for (int k = 1; k <= 8; k++) {
        F ev = centered ? mid : vmulq_n_f32(sum[3], eo[k][3]);
        F od = vmulq_n_f32(dif[3], eo[k][7]);
        for (int i = 0; i < 3; i++) {
            ev = vfmaq_n_f32(ev, sum[i], eo[k][i]);
            od = vfmaq_n_f32(od, dif[i], eo[k][i + 4]);
        }
        v[k] = k == 8 ? ev : ev + od;
        if (k < 8)
            v[16 - k] = ev - od;
    }
}
template <bool centered>
__attribute__((noinline)) void repair(const float *row, int pitch, Byte *out, int ds, int x,
                                      int y) {
    F v[16];
    compute<centered>(row, pitch, x, v);
    for (int k = 0; k < 16; k++)
        for (int j = 0; j < 4; j++)
            if (std::abs(std::round(v[k][j]) - v[k][j]) >= threshold)
                fix(out + k * ds, x + j, y + k);
}
template <bool centered, int extra = 0>
__attribute__((always_inline)) inline void pair16(const float *row, int pitch, Byte *out, int ds,
                                                  int x, int y) {
    F v[16];
    compute<centered>(row, pitch, x, v);
    U best = vdupq_n_u32(32767);
#pragma clang loop unroll(full)
    for (int k = 0; k < 16; k += 4) {
        U u[4];
        for (int i = 0; i < 4; i++) {
            u[i] = vreinterpretq_u32_f32(v[k + i] + 384.5f);
            best = vminq_u32(best, (u[i] + uint32_t(extra)) & vdupq_n_u32(32767u));
        }
        auto lo = vshrn_high_n_u32(vshrn_n_u32(u[0], 15), u[1], 15);
        auto hi = vshrn_high_n_u32(vshrn_n_u32(u[2], 15), u[3], 15);
        auto pix = vreinterpretq_u32_u8(vmovn_high_u16(vmovn_u16(lo), hi));
        auto *p = out + x + k * ds;
        vst1q_lane_u32((uint32_t *)p, pix, 0);
        vst1q_lane_u32((uint32_t *)(p + ds), pix, 1);
        vst1q_lane_u32((uint32_t *)(p + 2 * ds), pix, 2);
        vst1q_lane_u32((uint32_t *)(p + 3 * ds), pix, 3);
    }
    if (__builtin_expect(vminvq_u32(best) <= 2 * extra, 0) && budget > 0) {
        repair<centered>(row, pitch, out, ds, x, y);
    }
}
