// Untruncated Gaussian projected onto the exact stride-four integer grid.
// Truncate the *coefficients* at the desired radius. The discontinuity of
// the requested FIR then only affects narrow strips at its two endpoints.
struct Halo {
    int offset;
    double v[19];
};
Halo halo[4][2];
Rule smoothRules[4];
void prepare4() {
    for (int phase = 0; phase < 4; phase++)
        initRule(phase);
}
void smoothFit(const std::vector<double> &target) {
    int cut = 5 * sigma;
    for (double z : target)
        coeffs.push_back(float(z));
    for (int phase = 0; phase < 4; phase++) {
        auto a = solve(phase, true);
        int m = int(a.size()) / 2;
        auto &mask = smoothRules[phase];
        int center = cut / 4;
        mask.center = center;
        mask.tap.assign(a.begin() + m - center, a.begin() + m + center + 1);
        for (int side = 0; side < 2; side++) {
            auto &band = halo[phase][side];
            band.offset = (side ? cut : -cut) - 9;
            for (int t = 0; t < 19; t++) {
                int x = band.offset + t;
                double err = std::abs(x) <= cut ? target[x + cut] : 0.;
                for (int j = -center; j <= center; j++)
                    err -= a[m + j] * coeff(x + phase - 4 * j) / scale;
                band.v[t] = err;
            }
        }
    }
}
double query4(int x, int y, int c, bool smooth) {
    auto make = [&](Folded &r, int i, int n) {
        auto &mask = smooth ? smoothRules[i % 4] : masks[i % 4];
        int start = guard + i / 4 - mask.center;
        r.first = std::max(0, start);
        r.n = std::min(n - 1, start + int(mask.tap.size()) - 1) - r.first + 1;
        std::fill_n(r.v, r.n, 0.);
        for (int j = 0; j < int(mask.tap.size()); ++j)
            r.v[std::clamp(start + j - r.first, 0, r.n - 1)] += mask.tap[j];
    };
    Folded a, b;
    make(a, x, nx);
    make(b, y, ny);
    double sum = 0;
    for (int i = 0; i < a.n; i++) {
        auto p = buffer.data() + 4 * ((a.first + i) * py + b.first) + c;
        double part[4] = {};
        int j = 0;
        for (; j + 3 < b.n; j += 4)
            for (int l = 0; l < 4; l++) {
                int32_t v;
                std::memcpy(&v, p + 4 * (j + l), 4);
                part[l] = std::fma(double(v), b.v[j + l], part[l]);
            }
        double row = (part[0] + part[2]) + (part[1] + part[3]);
        for (; j < b.n; j++) {
            int32_t v;
            std::memcpy(&v, p + 4 * j, 4);
            row += double(v) * b.v[j];
        }
        sum += row * a.v[i];
    }
    return 128 + sum / 16777216.;
}
std::vector<float> coeffs;
// Four accumulators for 16 contiguous pixels of a single RGBA channel.
__attribute__((always_inline)) static inline void load16(F *v, const Byte *src, int c,
                                                         const float *g) {
    uint8x16_t a = vld4q_u8(src).val[c];
    int16x8_t l = vreinterpretq_s16_u16(vsubl_u8(vget_low_u8(a), vdup_n_u8(128)));
    int16x8_t h = vreinterpretq_s16_u16(vsubl_high_u8(a, vdupq_n_u8(128)));
    v[0] = vfmaq_f32(v[0], vcvtq_f32_s32(vmovl_s16(vget_low_s16(l))), vld1q_f32(g));
    v[1] = vfmaq_f32(v[1], vcvtq_f32_s32(vmovl_high_s16(l)), vld1q_f32(g + 4));
    v[2] = vfmaq_f32(v[2], vcvtq_f32_s32(vmovl_s16(vget_low_s16(h))), vld1q_f32(g + 8));
    v[3] = vfmaq_f32(v[3], vcvtq_f32_s32(vmovl_high_s16(h)), vld1q_f32(g + 12));
}
double stripes(const Byte *image, int stride, int x, int y, int c,
               const std::vector<double> &target) {
    int cut = 5 * sigma;
    const float *g = coeffs.data() + cut;
    auto pixel = [&](const Byte *row, int i) { return int(row[i * 4 + c]) - 128; };
    double sum = 0;
    int lo = std::max(-cut, -x), hi = std::min(cut, w - 1 - x);
    double left = 0, right = 0;
    for (int j = -cut; j < lo; ++j)
        left += target[j + cut];
    for (int j = hi + 1; j <= cut; ++j)
        right += target[j + cut];
    for (int k = 0; k < 2; k++) {
        const auto &a = halo[x % 4][k];
        const auto &b = halo[y % 4][k];
        int start = x + a.offset;
        float d[19];
        for (int l = 0; l < 19; l++) {
            d[l] = float(a.v[l]);
            if (!b.v[l])
                continue;
            auto row = image + std::clamp(y + b.offset + l, 0, h - 1) * stride;
            F part[4] = {};
            int j = lo;
            for (; j + 15 <= hi; j += 16)
                load16(part, row + 4 * (x + j), c, g + j);
            double v = vaddvq_f32((part[0] + part[1]) + (part[2] + part[3]));
            for (; j <= hi; j++)
                v += double(g[j]) * pixel(row, x + j);
            sum += b.v[l] * (v + left * pixel(row, 0) + right * pixel(row, w - 1));
        }
        int first = std::clamp(start, 0, w - 1), last = std::clamp(start + 18, 0, w - 1);
        double folded[19] = {};
        for (int u = 0; u < 19; u++)
            folded[std::clamp(start + u, 0, w - 1) - first] += a.v[u];
        double col = 0;
        for (int j = -cut; j <= cut; ++j) {
            auto row = image + std::clamp(y + j, 0, h - 1) * stride;
            double v = 0;
            if (last - first == 18) {
                F part[4] = {};
                load16(part, row + 4 * (first + 1), c, d + 1);
                v = vaddvq_f32((part[0] + part[1]) + (part[2] + part[3]));
                for (int r : {0, 17, 18})
                    v += folded[r] * pixel(row, first + r);
            } else
                for (int u = first; u <= last; u++)
                    v += folded[u - first] * pixel(row, u);
            col += v * g[j];
        }
        sum += col;
    }
    return sum;
}
