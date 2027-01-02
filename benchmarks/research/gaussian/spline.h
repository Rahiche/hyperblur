// SPDX-License-Identifier: MIT
// Inside namespace hb. Positive integer analysis followed by a dual FIR.
template <int N> class Spline {
    static_assert(N == 4 || N == 6);
    static constexpr int D = 4, R = N * 3 / 2, guard = (R + 3) / 4;
    static constexpr int scale = 1 << (2 * N);
    static constexpr auto coefficients() {
        std::array<int, 2 * R + 1> t{};
        t[0] = 1;
        for (int j = 0; j < N; j++)
            for (int i = 2 * R; i > 0; i--)
                for (int x = 1; x <= std::min(3, i); x++)
                    t[i] += t[i - x];
        return t;
    }
    static constexpr auto c = coefficients();
    int w, h, s, sigma, nx, ny, px, py;
    bool variance;
    int count(int n) { return (n + 2) / 4 + 2 * guard + 1; }
    std::vector<uint32_t> line;
    std::vector<float> buffer;
    using U = uint32x4_t;
    static constexpr int pitch(int n) { return (n + 15) & ~15; }
    int coeff(int x) { return std::abs(x) > R ? 0 : c[x + R]; }
    // Fit the sampled Gaussian to translates of the exact integer analysis
    // stencil. Banded Cholesky, then restore DC.
    std::vector<double> solve(int phase = 0) {
        int m = 5 * sigma / 4 + 1, len = 2 * m + 1;
        constexpr int B = 2 * R / 4;
        std::vector<double> y(len);
        std::vector<std::array<double, B + 1>> L(len);
        for (int i = 0; i < len; i++) {
            for (int j = std::max(0, i - B); j <= i; j++) {
                double d = 0;
                for (int x = -R; x <= R; x++)
                    d += coeff(x) * coeff(x + 4 * (i - j));
                for (int k = std::max(0, i - B); k < j; k++)
                    d -= L[i][i - k] * L[j][j - k];
                L[i][i - j] = i == j ? std::sqrt(d) : d / L[j][0];
            }
            double b = 0;
            for (int x = -R; x <= R; x++) {
                int u = (i - m) * 4 + x - phase;
                if (std::abs(u) <= 5 * sigma)
                    b += coeff(x) * std::exp(-.5 * u * u / (sigma * sigma));
            }
            for (int k = std::max(0, i - B); k < i; k++)
                b -= L[i][i - k] * y[k];
            y[i] = b / L[i][0];
        }
        double tot = 0;
        for (int i = len - 1; i >= 0; i--) {
            for (int k = i + 1; k <= std::min(len - 1, i + B); k++)
                y[i] -= L[k][k - i] * y[k];
            y[i] /= L[i][0];
            tot += y[i];
        }
        for (double &d : y)
            d /= tot;
        return y;
    }
    Axis axis(int n, int k, const std::vector<double> &y) {
        Axis t;
        int m = int(y.size()) / 2;
        for (int i = 0; i < k; i++) {
            int start = guard + (i - 4) * s / 4 - m;
            int a = std::clamp(start, 0, n - 1);
            int b = std::clamp(start + 2 * m, 0, n - 1);
            std::vector<double> r(b - a + 1);
            for (int j = 0; j <= 2 * m; j++)
                r[std::clamp(start + j, a, b) - a] += y[j];
            t.push_back({a, {r.begin(), r.end()}});
        }
        return t;
    }
    void vertical(const Byte *src, int stride, int y) {
        const Byte *p[2 * R + 1];
        for (int i = 0; i <= 2 * R; i++)
            p[i] = src + size_t(stride) * std::clamp(y + i - R, 0, h - 1);
        auto *v = line.data() + 4 * (guard * 4 + R);
        int j = 0;
        for (; j + 16 <= 4 * w; j += 16) {
            U z[4] = {};
#pragma clang loop unroll(full)
            for (int k = 0; k <= R; k++) {
                auto l = vld1q_u8(p[k] + j);
                uint16x8_t a, b;
                if (k < R) {
                    auto r = vld1q_u8(p[2 * R - k] + j);
                    a = vaddl_u8(vget_low_u8(l), vget_low_u8(r));
                    b = vaddl_high_u8(l, r);
                } else {
                    a = vmovl_u8(vget_low_u8(l));
                    b = vmovl_high_u8(l);
                }
                z[0] = vmlal_n_u16(z[0], vget_low_u16(a), c[k]);
                z[1] = vmlal_high_n_u16(z[1], a, c[k]);
                z[2] = vmlal_n_u16(z[2], vget_low_u16(b), c[k]);
                z[3] = vmlal_high_n_u16(z[3], b, c[k]);
            }
            for (int q = 0; q < 4; q++)
                vst1q_u32(v + j + 4 * q, z[q]);
        }
        for (; j < 4 * w; j++) {
            unsigned a = 0;
            for (int i = 0; i <= 2 * R; i++)
                a += p[i][j] * c[i];
            v[j] = a;
        }
        for (int i = 1; i <= guard * 4 + R; i++)
            vst1q_u32(v - 4 * i, vld1q_u32(v));
        for (int i = w; i <= (nx - 1 - guard) * 4 + R; i++)
            vst1q_u32(v + 4 * i, vld1q_u32(v + 4 * w - 4));
    }
    void horizontal(int y) {
        auto *row = line.data();
        for (int i = 0; i < nx; i++) {
            auto *p = row + 16 * i;
            // Exact integral dot product modulo 2^32. For order six the
            // centered result spans [-128,127] * 2^24 and fits int32.
            U t = vdupq_n_u32(uint32_t(0) - uint32_t(128) * scale * scale);
#pragma clang loop unroll(full)
            for (int k = 0; k <= R; k++) {
                U u = vld1q_u32(p + 4 * k);
                if (k < R)
                    u += vld1q_u32(p + 4 * (2 * R - k));
                t = vmlaq_n_u32(t, u, c[k]);
            }
            vst1q_f32(buffer.data() + 4 * (i * py + y),
                      vcvtq_n_f32_s32(vreinterpretq_s32_u32(t), 4 * N));
        }
    }
    struct Rule {
        int center;
        std::vector<double> tap;
        double error = 0;
    };
    std::array<Rule, 4> masks{};
    std::array<Rule, 16> masks8{};
#ifdef DEEP
    int spacing;
    int nx_mid = 0, ny_mid = 0, px_mid = 0, py_mid = 0;
    std::vector<float> mid;
#else
    static constexpr int spacing = 8;
#endif

#ifdef INDEXED
    struct Folded {
        int first;
        std::vector<double> v;
        double error;
    };
    std::vector<Folded> xx, yy, xx8, yy8;
    Folded fold(int i, int n, bool wide = false) {
        auto &a = wide ? masks8[i % spacing] : masks[i % 4];
        int f = (wide ? 3 + i / spacing : guard + i / 4) - a.center, e = f + int(a.tap.size()) - 1;
        auto bound = [n](int t) { return std::clamp(t, 0, n - 1); };
        Folded u{bound(f), std::vector<double>(bound(e) - bound(f) + 1), a.error};
        for (int j = f; j <= e; j++)
            u.v[bound(j) - u.first] += a.tap[j - f];
        return u;
    }
#else
    // Fold only when a particular output channel actually requests high
    // precision. Two small fixed packets replace O((width+height)*sigma)
    // precomputed doubles. Same coefficient order as the indexed version.
    struct Folded {
        int first, n;
        double error;
        double v[243];
    };
    void fold(Folded &u, int i, int n, bool wide) {
        const auto &a = wide ? masks8[i % spacing] : masks[i % 4];
        int f = (wide ? 3 + i / spacing : guard + i / 4) - a.center, e = f + int(a.tap.size()) - 1;
        auto bound = [n](int t) { return std::clamp(t, 0, n - 1); };
        u.first = bound(f);
        u.n = bound(e) - u.first + 1;
        u.error = a.error;
        std::fill_n(u.v, u.n, 0.);
        for (int j = f; j <= e; j++)
            u.v[bound(j) - u.first] += a.tap[j - f];
    }
#endif
    void initRule(int phase) {
        auto &r = masks[phase];
        r.tap = solve(phase);
        r.center = int(r.tap.size()) / 2;
        double sum = 0;
        for (int i = -5 * sigma; i <= 5 * sigma; i++)
            sum += std::exp(-.5 * i * i / (sigma * sigma));
        for (int i = -4 * r.center - R; i <= 4 * r.center + R; i++) {
            int j = i - phase;
            double g = std::abs(j) > 5 * sigma ? 0 : std::exp(-.5 * j * j / (sigma * sigma)) / sum;
            for (int t = std::max(-r.center, i / 4 - R / 4 - 2);
                 t <= std::min(r.center, i / 4 + R / 4 + 2); t++)
                g -= coeff(i - 4 * t) * r.tap[t + r.center] / scale;
            r.error += std::abs(g);
        }
    }

  public:
    double eval(int x, int y, int channel, double &bound, bool wide = false) {
#ifdef INDEXED
        auto &a = wide ? xx8[x] : xx[x], &b = wide ? yy8[y] : yy[y];
        int na = a.v.size(), nb = b.v.size();
#else
        Folded a, b;
        fold(a, x, wide ? nx8 : nx, wide);
        fold(b, y, wide ? ny8 : ny, wide);
        int na = a.n, nb = b.n;
#endif
        auto *f = wide ? coarser.data() : buffer.data();
        int sp = wide ? py8 : py;
        double z = 128;
        for (int i = 0; i < na; i++) {
            const auto *u = f + 4 * ((i + a.first) * sp + b.first) + channel;
            double p = 0, q = 0, r = 0, s = 0;
            int j = 0;
            for (; j + 3 < nb; j += 4) {
                p = std::fma(b.v[j], double(u[4 * j]), p);
                q = std::fma(b.v[j + 1], double(u[4 * j + 4]), q);
                r = std::fma(b.v[j + 2], double(u[4 * j + 8]), r);
                s = std::fma(b.v[j + 3], double(u[4 * j + 12]), s);
            }
            double d = (p + q) + (r + s);
            for (; j < nb; j++)
                d += b.v[j] * u[4 * j];
            z += d * a.v[i];
        }
        // Only stride-four rules carry error margins for perimeter queries.
        bound = 128 * (a.error + b.error + a.error * b.error) + .000009;
        return z;
    }
    // The "8" suffix denotes the coarse grid. With DEEP, also test a
    // third reduction stage (spacing 16) at sigma >= 64. Keep stride
    // four for independent perimeter checks regardless of spacing.
    Axis bx8, by8;
    int nx8, ny8, px8, py8;
    std::vector<float> coarser;
    void init8(int kx, int ky) {
#ifdef DEEP
        spacing = (sigma >= 64 && N == 6) ? 16 : 8;
        if (spacing == 16) {
            nx_mid = (w + 6) / 8 + 7;
            ny_mid = (h + 6) / 8 + 7;
            px_mid = pitch(nx_mid);
            py_mid = pitch(ny_mid);
            mid.resize(4 * px_mid * py_mid);
        }
#endif
        nx8 = (w + spacing - 2) / spacing + 7;
        ny8 = (h + spacing - 2) / spacing + 7;
        px8 = pitch(nx8);
        py8 = pitch(ny8);
        coarser.resize(4 * px8 * py8);
        std::vector<int> t(43);
        constexpr int g = 3;
        // r=21 for order 6. Center-pad shorter stencils.
        int wt[7] = {1};
        for (int i = 0; i < N; i++)
            for (int j = i + 1; j > 0; j--)
                wt[j] += wt[j - 1];
        for (int j = 0; j <= N; j++)
            for (int i = -R; i <= R; i++)
                t[21 + i + 4 * (j - N / 2)] += wt[j] * coeff(i);
#ifdef DEEP
        if (spacing == 16) {
            auto previous = t;
            t.assign(91, 0);
            for (int i = 0; i < 43; i++)
                for (int j = 0; j <= 6; j++)
                    t[i + 8 * j] += previous[i] * wt[j];
        }
#endif
        const int radius = 3 * (spacing - 1);
        int m = (5 * sigma + spacing - 1) / spacing + 1, len = 2 * m + 1;
        std::array<std::vector<float>, 4> z;
        for (int phase = 0; phase < spacing; phase++) {
            std::vector<std::array<double, 6>> L(len);
            std::vector<double> d(len);
            for (int i = 0; i < len; i++) {
                for (int j = std::max(0, i - 5); j <= i; j++) {
                    double a = 0;
                    for (int p = 0; p + spacing * (i - j) <= 2 * radius; ++p)
                        a += double(t[p]) * t[p + spacing * (i - j)];
                    for (int k = std::max(0, i - 5); k < j; k++)
                        a -= L[i][i - k] * L[j][j - k];
                    L[i][i - j] = i == j ? std::sqrt(a) : a / L[j][0];
                }
                double a = 0;
                for (int p = 0; p <= 2 * radius; p++) {
                    int x = (i - m) * spacing + p - radius - phase;
                    if (std::abs(x) <= 5 * sigma)
                        a += double(t[p]) * std::exp(-.5 * x * x / (sigma * sigma));
                }
                for (int k = std::max(0, i - 5); k < i; k++)
                    a -= L[i][i - k] * d[k];
                d[i] = a / L[i][0];
            }
            double total = 0;
            for (int i = len - 1; i >= 0; i--) {
                for (int k = i + 1; k <= std::min(len - 1, i + 5); k++)
                    d[i] -= L[k][k - i] * d[k];
                d[i] /= L[i][0];
                total += d[i];
            }
            auto &u = masks8[phase];
            u.center = m;
            for (double a : d) {
                u.tap.push_back(a / total);
                if (phase % 4 == 0)
                    z[phase / 4].push_back(float(a / total));
            }
        }
#ifdef INDEXED
        for (int i = 0; i < w; i++)
            xx8.push_back(fold(i, nx8, true));
        for (int i = 0; i < h; i++)
            yy8.push_back(fold(i, ny8, true));
#endif
        if (variance)
            for (int phase = 0; phase < spacing; phase += 4) {
                auto &v = z[phase / 4];
                double tot = 0, var = sigma * sigma - N * (spacing * spacing - 1.) / 12;
                for (int i = 0; i < len; i++) {
                    double x = (i - m) * spacing - phase;
                    v[i] = float(std::abs(x) <= 5 * sigma ? std::exp(-.5 * x * x / var) : 0.);
                    tot += v[i];
                }
                for (auto &a : v)
                    a /= tot;
            }
        auto fill = [&](int n, int k, Axis &axis) {
            for (int i = 0; i < k; i++) {
                int offset = (i - 4) * s;
                int x = int(std::floor(double(offset) / spacing));
                auto &u = z[(offset - spacing * x) / 4];
                int f = x + g - m;
                auto clamp = [n](int x) { return std::clamp(x, 0, n - 1); };
                int a = clamp(f), b = clamp(f + 2 * m);
                std::vector<double> v(b - a + 1);
                for (int j = 0; j < len; j++)
                    v[clamp(f + j) - a] += u[j];
                axis.push_back({a, {v.begin(), v.end()}});
            }
        };
        fill(nx8, kx, bx8);
        fill(ny8, ky, by8);
    }
    void cascade(float *tmp, int tp) {
        auto pass = [&](const float *src, float *dst, int n, int k, int sp, int dp) {
            for (int i = 0; i < k; i++) {
                const float *p[N + 1];
                for (int u = 0; u <= N; u++)
                    p[u] = src + std::clamp((i - 3) * 2 + guard + u - N / 2, 0, n - 1) * 4 * sp;
                for (int j = 0; j < sp; j += 4) {
                    for (int m = 0; m < 4; m++) {
                        int c = (m + j) * 4;
                        F a = vld1q_f32(p[0] + c) + vld1q_f32(p[N] + c);
                        F b = vld1q_f32(p[1] + c) + vld1q_f32(p[N - 1] + c);
                        F d = vld1q_f32(p[2] + c);
                        F z;
                        if constexpr (N == 6) {
                            d += vld1q_f32(p[4] + c);
                            z = vfmaq_n_f32(vfmaq_n_f32(a, b, 6), d, 15);
                            z = vfmaq_n_f32(z, vld1q_f32(p[3] + c), 20);
                        } else
                            z = vfmaq_n_f32(vfmaq_n_f32(a, b, 4), d, 6);
                        vst1q_f32(dst + 4 * ((m + j) * dp + i), z / float(1 << N));
                    }
                }
            }
        };
#ifdef DEEP
        if (spacing == 16) {
            pass(buffer.data(), tmp, nx, nx_mid, py, px_mid);
            pass(tmp, mid.data(), ny, ny_mid, px_mid, py_mid);
            pass(mid.data(), tmp, nx_mid, nx8, py_mid, tp);
            pass(tmp, coarser.data(), ny_mid, ny8, tp, py8);
            return;
        }
#endif
        pass(buffer.data(), tmp, nx, nx8, py, tp);
        pass(tmp, coarser.data(), ny, ny8, tp, py8);
    }
    std::vector<float> temp;
    void blur8(const Kernels &ops, float *out, int kx, int ky) {
        cascade(temp.data(), px8);
        ops.filter(coarser.data(), py8, work.data(), kx, bx8);
        ops.filter(work.data(), kx, out, ky, by8);
    }
    Axis bx, by;
    Spline(int W, int H, int T, int S, int kx, int ky, bool simple = false)
        : w(W), h(H), s(T), sigma(S), nx(count(w)), ny(count(h)), px(pitch(nx)), py(pitch(ny)),
          variance(simple), line(4 * (4 * nx + 2 * R + 16)), buffer(4 * size_t(px) * py) {
        for (int z = 0; z < 4; z++)
            initRule(z);
#ifdef INDEXED
        for (int i = 0; i < w; i++)
            xx.push_back(fold(i, nx));
        for (int i = 0; i < h; i++)
            yy.push_back(fold(i, ny));
#endif
        auto &a = masks[0].tap;
        init8(kx, ky);
#ifdef DEEP
        temp.resize(4 * py * std::max(px_mid, px8));
#else
        temp.resize(4 * py * px8);
#endif
        if (variance) {
            auto y = a;
            double total = 0, var = sigma * sigma - N * (16. - 1) / 12;
            for (int i = 0; i < (int)y.size(); i++) {
                double x = 4 * (i - int(y.size() / 2));
                y[i] = std::abs(x) <= 5 * sigma ? std::exp(-.5 * x * x / var) : 0.;
                total += y[i];
            }
            for (auto &b : y)
                b /= total;
            bx = axis(nx, kx, y);
            by = axis(ny, ky, y);
        } else {
            bx = axis(nx, kx, a);
            by = axis(ny, ky, a);
        }
    }
    std::vector<float> work;
    void reserve(int x) { work.resize(4 * size_t(py) * x); }
    void reduce(const Byte *src, int ss) {
        for (int y = 0; y < ny; y++) {
            vertical(src, ss, (y - guard) * 4);
            horizontal(y);
        }
    }
    void blur(const Kernels &ops, float *out, int kx, int ky) {
        ops.filter(buffer.data(), py, work.data(), kx, bx);
        ops.filter(work.data(), kx, out, ky, by);
    }
};
