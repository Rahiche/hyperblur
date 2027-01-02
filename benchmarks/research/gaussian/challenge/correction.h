// Additional functions and state inside hb::Experiment.
static constexpr int KNOT = 1 << 15, QUERY = 1 << 16, PROJECT_BOTH = 1 << 17, PROJ_Y = 1 << 18,
                     QUICK = 1 << 19, PAIR = 1 << 20, CENTER = 1 << 21;
struct Row {
    int first, n;
    double a[64];
};
std::vector<std::array<double, 8>> interpolation;
std::vector<std::array<double, 43>> shift;
std::vector<float> keep, aux;
Axis projectX, coarseX;

// Same analytic interpolator used to generate Precise's coefficients.
void prepare(int sigma) {
    for (int f = 0; f < s; ++f) {
        auto &b = interpolation.emplace_back();
        double sum = 0;
        for (int j = -3; j <= 4; ++j) {
            double u = double(f) / s;
            double d = (j - u) * s / sigma;
            double v = std::exp(.25 * d * d);
            for (int m = -3; m <= 4; m++)
                if (m != j)
                    v *= (u - m) / (j - m);
            b[j + 3] = v;
            sum += v;
        }
        for (double &v : b)
            v /= sum;
        auto &g = shift.emplace_back();
        double norm = 0;
        for (int j = -21; j <= 21; ++j) {
            double x = j - double(f) / s;
            double w = std::min(1., std::max(0., 20. + .5 / s + .5 - std::abs(x)));
            norm += g[j + 21] = std::exp(-x * x / 32.) * w;
        }
        for (double &v : g)
            v /= norm;
    }
    if (mode & PROJ_Y)
        keep.resize(q.rows.size());
    if (!(mode & PROJECT_BOTH))
        return;
    keep.resize(q.grid.size());
    aux.resize(q.grid.size());
    // Construct the transpose of the Precision interpolator along x.
    int count = q.blur_x.size();
    for (int i = 0; i < count; i++) {
        auto make = [&](int lo, int hi, int len, auto weight) {
            int start = std::clamp(lo, 0, len - 1);
            std::vector<double> d(std::clamp(hi, 0, len - 1) - start + 1);
            double norm = 0;
            for (int j = lo; j <= hi; j++) {
                double v = weight(j);
                d[std::clamp(j, 0, len - 1) - start] += v;
                norm += v;
            }
            for (double &v : d)
                v /= norm;
            return Tap{start, {d.begin(), d.end()}};
        };
        projectX.push_back(make((i - 8) * s + 1, i * s - 1, w, [&](int j) {
            int b = int(std::floor(double(j) / s));
            return interpolation[j - b * s][i - b - 1];
        }));
        coarseX.push_back(make(i - 20, i + 20, count, [&](int j) { return shift[0][j - i + 21]; }));
    }
}
void rule(Row &r, int pos, int count, bool knot) {
    int f = pos % s;
    if (knot) {
        r.first = pos / s + 1;
        r.n = 8;
        std::copy_n(interpolation[f].begin(), 8, r.a);
    } else {
        int first = pos / s + 4 - 21;
        r.first = std::max(0, first);
        r.n = std::min(count - 1, first + 42) - r.first + 1;
        std::fill_n(r.a, r.n, 0.);
        for (int j = 0; j < 43; ++j)
            r.a[std::clamp(j + first - r.first, 0, r.n - 1)] += shift[f][j];
    }
}
double query(int x, int y, int channel, bool extra = false) {
    bool knots = mode & KNOT, both = mode & PROJECT_BOTH, full = extra || (mode & PROJ_Y);
    // q.transposed and double projection are X-major. q.grid is Y-major.
    Row a, b;
    const float *src;
    int pitch;
    if (knots || both || full) {
        rule(b, y, n, knots);
        if (!full)
            rule(a, x, int(q.blur_x.size()), knots);
        else {
            a.first = std::max(0, x - 20 * s);
            a.n = std::min(w - 1, x + 20 * s) - a.first + 1;
        }
        src = extra ? retained.data() : knots ? q.transposed.data() : keep.data();
        pitch = py;
    } else {
        rule(a, y, n, false);
        rule(b, x, int(q.blur_x.size()), true);
        src = q.grid.data();
        pitch = q.px;
    }
    double sum = 128;
    for (int i = 0; i < a.n; ++i) {
        auto *u = src + 4 * ((a.first + i) * pitch + b.first) + channel;
        double v[4] = {};
        int j = 0;
        for (; j + 3 < b.n; j += 4)
            for (int t = 0; t < 4; t++)
                v[t] = std::fma(b.a[j + t], double(u[4 * (j + t)]), v[t]);
        double q0 = (v[0] + v[2]) + (v[1] + v[3]);
        for (; j < b.n; j++)
            q0 += b.a[j] * u[4 * j];
        double wt;
        if (full) {
            int col = a.first + i;
            wt = q.kernel[20 * s + col - x];
            if (col == 0)
                wt += q.tail[std::min(20 * s, x)];
            if (col == w - 1)
                wt += q.tail[std::min(20 * s, w - 1 - x)];
        } else
            wt = a.a[i];
        sum += wt * q0;
    }
    return sum;
}
static constexpr int SOURCE = 1 << 22, RETAIN_EDGE = 1 << 23, STRICT = 1 << 24;
int srcBudget = 0, directCount = 0;
const Byte *image = nullptr;
int srcStride = 0;
// Fallback for the most ambiguous point queries on a disjoint source.
// Sum pairs with the same Gaussian coefficient before conversion to double.
__attribute__((noinline)) double sourcePoint(int x, int y, int channel) {
    int r = 20 * s;
    auto *k = q.kernel.data() + r;
    auto component = [&](int iy) {
        auto *row = image + size_t(srcStride) * iy;
        int extent = std::min({r, x, w - 1 - x});
        double acc = k[0] * row[4 * x + channel];
        int j = 1;
        float64x2_t v0 = {}, v1 = {}, v2 = {}, v3 = {};
        auto add = [&](uint16x8_t pair, const double *a) {
            auto b = vcvtq_f32_u32(vmovl_u16(vget_low_u16(pair)));
            auto c = vcvtq_f32_u32(vmovl_high_u16(pair));
            v0 = vfmaq_f64(v0, vcvt_f64_f32(vget_low_f32(b)), vld1q_f64(a));
            v1 = vfmaq_f64(v1, vcvt_high_f64_f32(b), vld1q_f64(a + 2));
            v2 = vfmaq_f64(v2, vcvt_f64_f32(vget_low_f32(c)), vld1q_f64(a + 4));
            v3 = vfmaq_f64(v3, vcvt_high_f64_f32(c), vld1q_f64(a + 6));
        };
        for (; j + 7 <= extent; j += 8) {
            auto l = vld4_u8(row + 4 * (x - j - 7)).val[channel],
                 u = vld4_u8(row + 4 * (x + j)).val[channel];
            add(vaddl_u8(vrev64_u8(l), u), k + j);
        }
        for (; j <= extent; j++)
            acc += k[j] * (row[(x - j) * 4 + channel] + row[(x + j) * 4 + channel]);
        if (extent < r) {
            int last = std::min(r, std::max(x, w - 1 - x));
            acc += row[(x < w - 1 - x ? 0 : w - 1) * 4 + channel] * q.tail[extent];
            acc += row[(x < w - 1 - x ? w - 1 : 0) * 4 + channel] * q.tail[last];
            int dir = x < w - 1 - x ? 1 : -1;
            for (; j + 7 <= last; j += 8) {
                auto l = vld4_u8(row + 4 * (dir > 0 ? x + j : x - j - 7)).val[channel];
                add(vmovl_u8(dir > 0 ? l : vrev64_u8(l)), k + j);
            }
            for (; j <= last; j++)
                acc += k[j] * row[4 * (x + dir * j) + channel];
        }
        return acc + vaddvq_f64(vaddq_f64(vaddq_f64(v0, v1), vaddq_f64(v2, v3)));
    };
    int low = std::max(0, y - r), high = std::min(h - 1, y + r);
    double v = 0;
    for (int j = low; j <= high; j++) {
        double w = k[j - y];
        if (j == 0)
            w += q.tail[y];
        if (j == h - 1)
            w += q.tail[h - 1 - y];
        v += component(j) * w;
    }
    return v;
}
static constexpr int FIT = 1 << 25, SYMPROJ = 1 << 26;
void refit() {
    // Fit the same Gaussian to the exact (unfolded) cardinal
    // projection kernel of Precise, including the cutoff step.
    constexpr int M = 43;
    auto trace = [&](int x) {
        if (std::abs(x) >= 4 * s)
            return 0.;
        int j = int(std::floor(double(x) / s));
        return interpolation[x - j * s][3 - j] / s;
    };
    double autoCorr[8] = {};
    for (int d = 0; d < 8; d++)
        for (int x = -4 * s + 1; x < 4 * s; x++)
            autoCorr[d] += trace(x) * trace(x - d * s);
    double L[M][M] = {};
    for (int i = 0; i < M; i++)
        for (int j = std::max(0, i - 7); j <= i; j++) {
            double v = autoCorr[i - j];
            for (int k = std::max(0, i - 7); k < j; k++)
                v -= L[i][k] * L[j][k];
            L[i][j] = i == j ? std::sqrt(v) : v / L[j][j];
        }
    for (int p = 0; p < s; p++) {
        auto &v = shift[p];
        for (int i = 0; i < M; i++) {
            double u = 0;
            for (int x = -4 * s + 1; x < 4 * s; x++) {
                int j = x + (i - 21) * s - p;
                if (std::abs(j) <= s * 20)
                    u += trace(x) * q.kernel[j + s * 20];
            }
            for (int k = std::max(0, i - 7); k < i; k++)
                u -= v[k] * L[i][k];
            v[i] = u / L[i][i];
        }
        double t = 0;
        for (int i = M - 1; i >= 0; i--) {
            for (int k = i + 1; k <= std::min(M - 1, i + 7); ++k)
                v[i] -= L[k][i] * v[k];
            t += v[i] /= L[i][i];
        }
        for (double &val : v)
            val /= t;
    }
}
template <int block> void symProject(const Byte *src, int ss) {
    int spacing = block ? block : s;
    // Pair phases k and s-k of the transpose projection. Work on
    // adjacent RGBA pixels and rotate a ring of destination knots.
    std::fill(q.rows.begin(), q.rows.end(), 0.f);
    for (int b = -8; b < n - 1; b++) {
        const Byte *p[24];
        for (int k = 0; k < s; k++)
            p[k] = src + size_t(std::clamp(b * s + k, 0, h - 1)) * ss;
        for (int x = 0; x < w; x += 2) {
            F e[4][2] = {}, o[4][2] = {};
            auto read = [&](int k) {
                return x + 1 < w ? vld1_u8(p[k] + 4 * x)
                                 : vreinterpret_u8_u32(vld1_dup_u32(
                                       reinterpret_cast<const uint32_t *>(p[k] + 4 * x)));
            };
            auto c0 = read(0);
            auto mid = read(spacing / 2);
            auto cv = [](int16x8_t a, int j) {
                return j == 0 ? vcvtq_f32_s32(vmovl_s16(vget_low_s16(a)))
                              : vcvtq_f32_s32(vmovl_high_s16(a));
            };
            for (int k = 1; k < spacing / 2; k++) {
                auto a = read(k), z = read(spacing - k);
                auto sum = vreinterpretq_s16_u16(vaddl_u8(a, z) - vdupq_n_u16(256));
                auto dif = vreinterpretq_s16_u16(vsubl_u8(a, z));
                for (int t = 0; t < 2; t++) {
                    auto u = cv(sum, t), v = cv(dif, t);
#pragma clang loop unroll(full)
                    for (int i = 0; i < 4; i++) {
                        e[i][t] = vfmaq_n_f32(e[i][t], u, eo[k][i]);
                        o[i][t] = vfmaq_n_f32(o[i][t], v, eo[k][i + 4]);
                    }
                }
            }
            if constexpr (block == 16) {
                if (x + 1 < w && b >= -1 && b <= n - 9) {
#pragma clang loop unroll(full)
                    for (int t = 0; t < 2; t++) {
                        F u = cv(vreinterpretq_s16_u16(vsubl_u8(mid, vdup_n_u8(128))), t);
                        F v = cv(vreinterpretq_s16_u16(vsubl_u8(c0, vdup_n_u8(128))), t);
                        auto dst = q.rows.data() + 4 * ((x + t) * py + b + 1);
#pragma clang loop unroll(full)
                        for (int i = 0; i < 4; i++) {
                            F a = vfmaq_n_f32(e[i][t], u, table[8][i]);
                            F left = a + o[i][t];
                            if (i == 3)
                                left += v;
                            vst1q_f32(dst + 4 * i,
                                      vfmaq_n_f32(vld1q_f32(dst + 4 * i), left, 1.f / 16));
                            vst1q_f32(dst + 4 * (7 - i), vfmaq_n_f32(vld1q_f32(dst + 4 * (7 - i)),
                                                                     a - o[i][t], 1.f / 16));
                        }
                    }
                    continue;
                }
            }
            for (int t = 0; t < std::min(2, w - x); t++) {
                F u = cv(vreinterpretq_s16_u16(vsubl_u8(mid, vdup_n_u8(128))), t);
                F v = cv(vreinterpretq_s16_u16(vsubl_u8(c0, vdup_n_u8(128))), t);
                for (int i = 0; i < 4; i++) {
                    F a = vfmaq_n_f32(e[i][t], u, table[spacing / 2][i]);
                    auto add = [&](int j, F val) {
                        int idx = b + 1 + j;
                        if (idx < 0 || idx >= n)
                            return;
                        auto dst = q.rows.data() + 4 * ((x + t) * py + idx);
                        vst1q_f32(dst, vfmaq_n_f32(vld1q_f32(dst), val, 1.f / spacing));
                    };
                    F left = a + o[i][t];
                    if (i == 3)
                        left += v;
                    add(i, left);
                    add(7 - i, a - o[i][t]);
                }
            }
        }
    }
}
static constexpr int AGAIN = 1 << 27, BALANCE = 1 << 28, PROGRESSIVE = 1 << 29, LIGHTER = 1 << 30;
std::vector<float> retained;
void blocked(const float *rows) {
    // Avoid a 127-element accumulation chain for the second projection.
    for (int i = 0; i < int(projectX.size()); i++) {
        auto &t = projectX[i];
        for (int j = 0; j < py; j += 4) {
            F f[4][4] = {};
            auto *p = rows + 4 * (py * t.first + j);
            int k = 0;
            for (; k + 4 <= int(t.weights.size()); k += 4) {
#pragma clang loop unroll(full)
                for (int b = 0; b < 4; b++) {
                    for (int z = 0; z < 4; z++)
                        f[b][z] = vfmaq_n_f32(f[b][z], vld1q_f32(p + 4 * z), t.weights[k + b]);
                    p += py * 4;
                }
            }
            for (; k < int(t.weights.size()); k++) {
                for (int z = 0; z < 4; z++)
                    f[0][z] = vfmaq_n_f32(f[0][z], vld1q_f32(p + 4 * z), t.weights[k]);
                p += py * 4;
            }
            for (int z = 0; z < 4; z++)
                vst1q_f32(aux.data() + 4 * ((j + z) * q.px + i),
                          (f[0][z] + f[1][z]) + (f[2][z] + f[3][z]));
        }
    }
}
