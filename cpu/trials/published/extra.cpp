// Standalone ARM64 implementations for the published algorithm comparison.
// One separable pass at a time, rows batched for tiled transposes.
#include <Accelerate/Accelerate.h>
#include <arm_neon.h>
#include <cmath>
#include <memory>
#include <complex>
#include <algorithm>
#include <vector>
#include <array>
#include <cassert>
#include <cstdint>
#include <cstring>
#include <type_traits>

using byte = uint8_t;
using F = float32x4_t;
using D = float64x2_t;
using C = std::complex<double>;
using std::vector;

struct Filter {
    int w, h, sigma, r;
    Filter(int x, int y, int s) : w(x), h(y), sigma(s), r(5 * s) {}
    virtual ~Filter() = default;
    virtual void apply(const byte *, byte *) = 0;
};
inline F mac(F a, F b, float s) { return vfmaq_n_f32(a, b, s); }
inline D mac(D a, D b, double s) { return vfmaq_n_f64(a, b, s); }
template <class T> using Vec = typename std::conditional<sizeof(T) == 4, F, D>::type;
template <class T> struct Color {
    T v[4];
};
template <class T> struct Lines : Filter {
    static constexpr int B = 16;
    using Pixel = Color<T>;
    using V = Vec<T>;
    static constexpr int L = 16 / sizeof(T);
    #include "recheck.h"
    // The intermediate is stored transposed, with a small pad to avoid cache conflicts.
    int pitch, n;
    std::unique_ptr<Pixel[]> tmp, strip;
    Lines(int w, int h, int s)
        : Filter(w, h, s), pitch(((h + 15) / 16) * 16 + 4), n(std::max(w, h) + 64 * s + 32),
          tmp(new Pixel[size_t(w) * pitch]), strip(new Pixel[size_t(n) * B]) {}
    static void unpack(const byte *p, Pixel *a, int len) {
        int x = 0;
        for (; x + 3 < len; x += 4) {
            auto v = vld1q_u8(p + 4 * x);
            auto lo = vreinterpretq_s16_u16(vsubl_u8(vget_low_u8(v), vdup_n_u8(128)));
            auto hi = vreinterpretq_s16_u16(vsubl_u8(vget_high_u8(v), vdup_n_u8(128)));
            F y[] = {vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo))), vcvtq_f32_s32(vmovl_high_s16(lo)),
                     vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi))), vcvtq_f32_s32(vmovl_high_s16(hi))};
            for (int k = 0; k < 4; k++) {
                auto *dst = a[x + k].v;
                if constexpr (sizeof(T) == 4)
                    vst1q_f32(dst, y[k]);
                else {
                    vst1q_f64(dst, vcvt_f64_f32(vget_low_f32(y[k])));
                    vst1q_f64(dst + 2, vcvt_high_f64_f32(y[k]));
                }
            }
        }
        for (; x < len; x++)
            for (int j = 0; j < 4; j++)
                a[x].v[j] = T(int(p[x * 4 + j]) - 128);
    }
    static uint32_t pack(Pixel a) {
        uint16x4_t t;
        if constexpr (sizeof(T) == 4) {
            t = vqmovun_s32(vcvtq_s32_f32(vld1q_f32(a.v) + 128.5f));
        } else {
            auto lo = vcvtq_s64_f64(vld1q_f64(a.v) + 128.5);
            auto hi = vcvtq_s64_f64(vld1q_f64(a.v + 2) + 128.5);
            t = vqmovun_s32(vmovn_high_s64(vmovn_s64(lo), hi));
        }
        return vget_lane_u32(vreinterpret_u32_u8(vqmovn_u16(vcombine_u16(t, t))), 0);
    }
    template <class Op> void passes(const byte *x, byte *y, Op op) {
        auto a = strip.get();
        auto t = tmp.get();
        for (int i = 0; i < h; i += B) {
            int end = std::min(B, h - i);
            for (int j = 0; j < end; j++) {
                auto p = a + j * n;
                unpack(x + 4 * (i + j) * w, p, w);
                op(p, w);
            }
            for (int j = 0; j < w; j++)
                for (int u = 0; u < end; u++)
                    t[j * pitch + i + u] = a[n * u + j];
        }
        for (int i = 0; i < w; i += B) {
            int end = std::min(B, w - i);
            for (int j = 0; j < end; j++) {
                auto p = a + j * n;
                std::memcpy(p, t + (i + j) * pitch, h * sizeof(Pixel));
                op(p, h);
            }
            for (int j = 0; j < h; j++)
                for (int u = 0; u < end; u++) {
                    uint32_t v = recheck(x, i + u, j, a[n * u + j]);
                    std::memcpy(y + 4 * (j * w + i + u), &v, 4);
                }
        }
    }
    static inline V load(const T *p) {
        if constexpr (sizeof(T) == 4)
            return vld1q_f32(p);
        else
            return vld1q_f64(p);
    }
    static inline void store(T *p, V v) {
        if constexpr (sizeof(T) == 4)
            vst1q_f32(p, v);
        else
            vst1q_f64(p, v);
    }
    static constexpr int lanes = L;
};

// DCT-V expansion on [-R,R]. Normalize to preserve constants. The last K
// coefficients are indexed starting at one, DC is always included separately.
// Otsuka et al.'s two FMA recurrence, reusing the previous window difference.
template <class T, int K> struct Sliding : Lines<T> {
    using Base = Lines<T>;
    using Base::load;
    using Base::r;
    using Base::store;
    using typename Base::Pixel;
    using typename Base::V;
    T beta[K], feed[K], dc;
    vector<Pixel> pad;
    Sliding(int w, int h, int s, int radius) : Base(w, h, s), pad(std::max(w, h) + 4 * radius + 8) {
        r = radius;
        int n = 2 * r + 1;
        double z = 0;
        vector<double> g(r + 1);
        for (int i = 0; i <= r; ++i)
            z += (1 + (i != 0)) * (g[i] = std::exp(-.5 * i * i / (s * s)));
        dc = 1. / n;
        for (int k = 1; k <= K; ++k) {
            double q = 2 * M_PI * k / n, a = 1;
            for (int i = 1; i <= r; ++i)
                a += 2 * g[i] * std::cos(q * i);
            feed[k - 1] = 2 * a / (n * z) * std::cos(q * r);
            beta[k - 1] = 2 * std::cos(q);
        }
    }
    void line(Pixel *p, int n) {
        Pixel *q = pad.data() + 3 * r + 2;
        std::fill(q - 3 * r - 2, q, p[0]);
        std::memcpy(q, p, n * sizeof(Pixel));
        std::fill(q + n, q + n + r, p[n - 1]);
        for (int c = 0; c < 4; c += Base::lanes) {
            V sum = load(p[0].v + c) * T(2 * r + 1);
            V a[K] = {}, b[K] = {}, prev = {};
            for (int i = -r + 1; i < n; i++) {
                V diff = load(q[i + r].v + c) - load(q[i - r - 1].v + c);
                sum += diff;
                V delta = diff - prev;
                prev = diff;
                V v = sum * dc;
#pragma clang loop unroll(full)
                for (int j = 0; j < K; ++j) {
                    V val = mac(mac(-b[j], delta, feed[j]), a[j], beta[j]);
                    b[j] = a[j];
                    a[j] = val;
                    v += val;
                }
                if (i >= 0)
                    store(p[i].v + c, v);
            }
        }
    }
    void apply(const byte *x, byte *y) override {
        this->initCheck();
        this->passes(x, y, [&](Pixel *p, int n) { line(p, n); });
    }
};

// Vliet-Young-Verbeek. Constant extension, including the decay of the
// forward state into the right tail. Precompute its linear map once.
template <class T, int K> struct Recursive : Lines<T> {
    using Base = Lines<T>;
    using Base::load;
    using Base::store;
    using typename Base::Pixel;
    using typename Base::V;
    T alpha, b[K], map[K][K];
    Recursive(int w, int h, int s) : Base(w, h, s) {
        std::array<C, K> poles;
        if constexpr (K == 2)
            poles = {C(1.69593, .5996), C(1.69593, -.5996)};
        if constexpr (K == 3)
            poles = {C(1.41650, 1.00829), C(1.41650, -1.00829), C(1.86543)};
        if constexpr (K == 5)
            poles = {C(.8643, 1.45389), C(.8643, -1.45389), C(1.61433, .83134), C(1.61433, -.83134),
                     C(1.87504)};
        double lo = .1, hi = 10. * s;
        for (int i = 0; i < 64; i++) {
            double q = (lo + hi) / 2, v = 0;
            for (C z : poles) {
                C a = std::pow(z, 1. / q);
                v += 2 * (a / ((a - 1.) * (a - 1.))).real();
            }
            if (v < s * s)
                lo = q;
            else
                hi = q;
        }
        C poly[K + 1] = {1};
        for (C z : poles)
            for (int i = K; i > 0; i--)
                poly[i] -= poly[i - 1] * std::pow(z, -1. / hi);
        double g = 1;
        for (int i = 0; i < K; i++) {
            b[i] = -poly[i + 1].real();
            g -= double(b[i]);
        }
        alpha = g;
        int m = 32 * s;
        for (int j = 0; j < K; ++j) {
            vector<double> a(m + 2 * K);
            a[K - 1 - j] = 1;
            for (int i = K; i < K + m; i++)
                for (int l = 0; l < K; l++)
                    a[i] += double(b[l]) * a[i - 1 - l];
            for (int i = m + K - 1; i >= K; i--) {
                double v = a[i] * g;
                for (int l = 0; l < K; l++)
                    v += double(b[l]) * a[i + 1 + l];
                a[i] = v;
            }
            for (int i = 0; i < K; i++)
                map[i][j] = a[K + i];
        }
    }
    void line(Pixel *p, int n) {
        for (int c = 0; c < 4; c += Base::lanes) {
            V state[K], tail[K];
            V last = load(p[n - 1].v + c);
            for (auto &v : state)
                v = load(p[0].v + c);
            auto step = [&](Pixel &a) {
                V t = load(a.v + c) * alpha;
#pragma clang loop unroll(full)
                for (int j = K - 1; j >= 0; --j) {
                    t = mac(t, state[j], b[j]);
                    if (j)
                        state[j] = state[j - 1];
                }
                store(a.v + c, t);
                state[0] = t;
            };
            for (int i = 0; i < n; i++)
                step(p[i]);
            for (int l = 0; l < K; l++) {
                tail[l] = last;
                for (int j = 0; j < K; j++)
                    tail[l] = mac(tail[l], state[j] - last, map[l][j]);
            }
            for (int j = 0; j < K; j++)
                state[j] = tail[j];
            for (int i = n - 1; i >= 0; i--)
                step(p[i]);
        }
    }
    void apply(const byte *x, byte *y) override {
        this->initCheck();
        this->passes(x, y, [&](Pixel *p, int n) { line(p, n); });
    }
};

// vDSP real FFT with overlap-save. Scale the fixed kernel once and exploit
// its real spectrum. Transform odd and even samples as split-complex data.
template <class T> struct Fourier : Lines<T> {
    using Base = Lines<T>;
    using Base::r;
    using typename Base::Pixel;
    static constexpr bool single = sizeof(T) == 4;
    using Split = std::conditional_t<single, DSPSplitComplex, DSPDoubleSplitComplex>;
    using Setup = std::conditional_t<single, FFTSetup, FFTSetupD>;
    int logN, N;
    Setup plan;
    vector<T> buf, ker;
    vector<Pixel> src;
    void fft(Split z, int direction) {
        if constexpr (single)
            vDSP_fft_zrip(plan, &z, 1, logN, direction);
        else
            vDSP_fft_zripD(plan, &z, 1, logN, direction);
    }
    Fourier(int w, int h, int s, int l)
        : Base(w, h, s), logN(l), N(1 << l), buf(N), ker(N / 2),
          src(std::max(w, h) + N + 2 * r + 2) {
        assert(N > 2 * r);
        if constexpr (single)
            plan = vDSP_create_fftsetup(l, kFFTRadix2);
        else
            plan = vDSP_create_fftsetupD(l, kFFTRadix2);
        Split z{buf.data(), buf.data() + N / 2};
        double total = 0;
        for (int i = -r; i <= r; ++i) {
            double v = std::exp(-.5 * i * i / (s * s));
            total += v;
            int j = (i + N) % N;
            (j % 2 ? z.imagp : z.realp)[j / 2] = v;
        }
        fft(z, FFT_FORWARD);
        for (int i = 0; i < N / 2; i++)
            ker[i] = z.realp[i] / (4. * N * total);
        ny = z.imagp[0] / (4. * N * total);
    }
    T ny;
    ~Fourier() override {
        if constexpr (single)
            vDSP_destroy_fftsetup(plan);
        else
            vDSP_destroy_fftsetupD(plan);
    }
    void line(Pixel *p, int n) {
        Split z{buf.data(), buf.data() + N / 2};
        auto q = src.data() + r;
        std::fill_n(src.data(), r, p[0]);
        std::memcpy(q, p, n * sizeof(Pixel));
        std::fill_n(q + n, N, p[n - 1]);
        for (int a = 0; a < n; a += N - 2 * r) {
            const auto *v = q + a - r;
            int m = std::min(n - a, N - 2 * r);
            for (int c = 0; c < 4; c++) {
                for (int i = 0; i < N / 2; i++) {
                    z.realp[i] = v[2 * i].v[c];
                    z.imagp[i] = v[2 * i + 1].v[c];
                }
                fft(z, FFT_FORWARD);
                T high = z.imagp[0] * ny;
                if constexpr (single) {
                    vDSP_vmul(z.realp, 1, ker.data(), 1, z.realp, 1, N / 2);
                    vDSP_vmul(z.imagp, 1, ker.data(), 1, z.imagp, 1, N / 2);
                } else {
                    vDSP_vmulD(z.realp, 1, ker.data(), 1, z.realp, 1, N / 2);
                    vDSP_vmulD(z.imagp, 1, ker.data(), 1, z.imagp, 1, N / 2);
                }
                z.imagp[0] = high;
                fft(z, FFT_INVERSE);
                for (int i = 0; i < m; i += 2) {
                    p[a + i].v[c] = z.realp[(r + i) / 2];
                    if (i + 1 < m)
                        p[a + i + 1].v[c] = z.imagp[(r + i) / 2];
                }
            }
        }
    }
    void apply(const byte *x, byte *y) override {
        this->initCheck();
        this->passes(x, y, [&](Pixel *p, int n) { line(p, n); });
    }
};
extern "C" Filter *make(int w, int h, int s, int method, int v) {
    if (s < 16 || s > 96 || s % 16 || w < 2 || h < 2 || w > 8192 || h > 8192)
        return nullptr;
    if (method >= 10 && method <= 50 && (v <= 0 || v > 5 * s || v < method % 20))
        return nullptr;
    switch (method) {
    case 1:
        return new Recursive<float, 2>(w, h, s);
    case 2:
        return new Recursive<double, 3>(w, h, s);
    case 3:
        return new Recursive<double, 5>(w, h, s);
    case 10:
        return new Sliding<float, 3>(w, h, s, v);
    case 11:
        return new Sliding<float, 5>(w, h, s, v);
    case 12:
        return new Sliding<double, 3>(w, h, s, v);
    case 13:
        return new Sliding<double, 5>(w, h, s, v);
    case 14:
        return new Sliding<double, 8>(w, h, s, v);
    case 15:
        return new Sliding<double, 10>(w, h, s, v);
    case 16:
        return new Sliding<double, 12>(w, h, s, v);
    case 17:
        return new Sliding<double, 16>(w, h, s, v);
    case 18:
        return new Sliding<double, 24>(w, h, s, v);
    case 19:
        return new Sliding<double, 32>(w, h, s, v);
    case 20:
        return new Sliding<double, 9>(w, h, s, v);
    case 60:
        if (v >= 10 && v <= 14)
            return new Fourier<float>(w, h, s, v);
        break;
    case 61:
        if (v >= 10 && v <= 14)
            return new Fourier<double>(w, h, s, v);
        break;
    }
    return nullptr;
}
extern "C" void destroy(Filter *p) { delete p; }
extern "C" void run_filter(Filter *p, const byte *src, byte *dst) { p->apply(src, dst); }
