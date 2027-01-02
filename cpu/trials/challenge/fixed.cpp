// SPDX-License-Identifier: MIT
#include "area.h"
#include <arm_neon.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <memory>
#include <cstdio>
#include <stdexcept>
#include "hyperblur.h"
namespace hb {
using F = float32x4_t;
using Byte = uint8_t;
using Steady = std::chrono::steady_clock;

struct Band {
    int y0, count;
    std::array<std::array<float, 8>, 32> weight{};
};

#include "spline.h"
// See build() below for the paths plugged into the benchmark. The stream
// controls use the same Precision coefficients. Spline paths replace the
// entire input projection and two Gaussian passes up to the output knots.
class Experiment {
    std::unique_ptr<Spline<6>> dual;
    std::unique_ptr<Spline<4>> coarse;
    Precision q;
    int w, h, s, n, py;
    std::vector<Band> bands;
    float tap(int i, int y) const {
        const auto &t = q.project_y[i];
        int d = y - t.first;
        return unsigned(d) < t.weights.size() ? t.weights[d] : 0;
    }
    void init() {
        // Map each source row into its consecutive eight live destinations.
        for (int i = 0; i <= n - 8; ++i) {
            int lo = i == 0 ? 0 : 1 + (i - 1) * s, hi = i == n - 8 ? h : std::min(h, 1 + i * s);
            if (lo > h)
                lo = h;
            Band b{lo, hi - lo};
            for (int y = lo; y < hi; ++y) {
                for (int k = 0; k < 8; ++k)
                    b.weight[y - lo][k] = tap(i + k, y);
            }
            bands.push_back(b);
        }
        // Last row may have contributions to extra guard knots.
        for (int i = 0; i < n; ++i) {
            auto &t = q.project_y[i];
            for (int j = 0; j < int(t.weights.size()); ++j) {
                int y = j + t.first;
                int b = y == 0 ? 0 : 1 + (y - 1) / s;
                if ((b > i || b + 7 < i) && t.weights[j] != 0 && y != h - 1)
                    throw std::runtime_error("bad band");
            }
        }
    }
    template <int M> inline void projectColumn(const Byte *src, int ss, float *dst) {
        F v[8][M] = {};
        for (int i = 0; i < int(bands.size()); ++i) {
            const Band &band = bands[i];
            const auto *p = src + ss * band.y0;
            for (int r = 0; r < band.count; r++, p += ss) {
                auto a = vreinterpretq_s16_u16(vsubl_u8(vld1_u8(p), vdup_n_u8(128)));
                F in[M] = {vcvtq_f32_s32(vmovl_s16(vget_low_s16(a))),
                           vcvtq_f32_s32(vmovl_high_s16(a))};
#pragma clang loop unroll(full)
                for (int k = 0; k < 8; ++k)
                    for (int z = 0; z < M; ++z)
                        v[k][z] = vfmaq_n_f32(v[k][z], in[z], band.weight[r][k]);
            }
            for (int z = 0; z < M; ++z)
                vst1q_f32(dst + 4 * (i + py * z), v[0][z]);
            for (int k = 0; k < 7; k++)
                for (int z = 0; z < M; z++)
                    v[k][z] = v[k + 1][z];
            for (int z = 0; z < M; z++)
                v[7][z] = vdupq_n_f32(0);
        }
        for (int k = 0; k < 7; k++)
            for (int z = 0; z < M; z++)
                vst1q_f32(dst + 4 * (n - 7 + k + py * z), v[k][z]);
    }
    void project(const Byte *src, int ss) {
        auto *out = q.rows.data();
        for (int x = 0; x + 2 <= w; x += 2)
            projectColumn<2>(src + 4 * x, ss, out + x * 4 * py);
        if (w & 1) {
            for (int i = 0; i < n; i++)
                for (int c = 0; c < 4; c++) {
                    const auto &t = q.project_y[i];
                    float v = 0;
                    for (int j = 0; j < int(t.weights.size()); j++)
                        v = std::fma(t.weights[j],
                                     float(src[(j + t.first) * ss + 4 * (w - 1) + c]) - 128.f, v);
                    out[((w - 1) * py + i) * 4 + c] = v;
                }
        }
        for (int i = 1 + (h - 2) / s + 8; i < n; i++) {
            for (int x = 0; x < (w & ~1); x++)
                for (int z = 0; z < 4; z++)
                    out[4 * (x * py + i) + z] =
                        (float(src[(h - 1) * ss + x * 4 + z]) - 128.f) * tap(i, h - 1);
        }
    }
    void originalProject(const Byte *src, int ss) {
        int bytes = w * 4;
        for (int i = 0; i < n; ++i) {
            auto &t = q.project_y[i];
            auto *p = src + size_t(t.first) * ss;
            float *out = q.rows.data() + 4 * i;
            int j = bytes & ~31;
            if (j)
                q.ops.project(p, ss, out, py, j, t);
            for (; j < bytes; j++) {
                float v = 0;
                for (size_t k = 0; k < t.weights.size(); ++k)
                    v += t.weights[k] * (float(p[k * ss + j]) - 128);
                out[4 * size_t(j / 4) * py + j % 4] = v;
            }
        }
    }
    // Process sixteen RGBA vectors per coefficient. Preserve each
    // accumulator's source order, including the folded footprint tails.
    template <int M> void fx(const float *src, int pitch, float *dst, int dp, const Axis &axis) {
        for (int i = 0; i < (int)axis.size(); i++) {
            auto &t = axis[i];
            for (int j = 0; j < pitch; j += M) {
                F acc[M] = {};
                auto *u = src + 4 * (pitch * t.first + j);
                for (float a : t.weights) {
#pragma clang loop unroll(full)
                    for (int z = 0; z < M; z++)
                        acc[z] = vfmaq_n_f32(acc[z], vld1q_f32(u + 4 * z), a);
                    u += 4 * pitch;
                }
                for (int z = 0; z < M; z++)
                    vst1q_f32(dst + 4 * ((z + j) * dp + i), acc[z]);
            }
        }
    }
    std::vector<std::array<double, 4>> profile;
    void perimeter(const Byte *src, int ss, double tolerance = .001) {
        int r = int(q.kernel.size()) / 2;
        auto *out = q.edges.data();
        for (int side = 0; side < 4; side++) {
            bool col = side >= 2;
            int n = col ? h : w, d = col ? w : h;
            int along = col ? ss : 4, normal = col ? 4 : ss;
            int fixed = (side & 1) ? d - 1 : 0;
            int begin = std::max(0, fixed - r), end = std::min(d - 1, fixed + r);
            auto *k = q.kernel.data() + r;
            auto *tail = q.tail.data();
            int covered = -1;
            int coveredCh[4] = {-1, -1, -1, -1};
            for (int i = 0; i < n; i++) {
                int x = col ? fixed : i, y = col ? i : fixed;
                auto *a = q.phases[y % s].weights.data();
                auto *p = q.rows.data() + 4 * ((y / s + 1) * w + x);
                double v[4] = {128, 128, 128, 128};
                for (int j = 0; j < 8; j++)
                    for (int c = 0; c < 4; c++)
                        v[c] += double(p[j * 4 * w + c]) * a[j];
                for (int c = 0; c < 4; c++) {
                    if (std::abs(v[c] - std::floor(v[c]) - .5) < tolerance) {
                        int first = std::max(0, i - r), last = std::min(n - 1, i + r);
                        int j = std::max(covered + 1, first);
                        // Vertical sides read contiguous normal rows. Horizontal
                        // sides use complete vectors in the along-edge direction.
                        if (!col) {
                            for (; j + 3 < n && j <= last; j += 4) {
                                float64x2_t a[8];
                                auto *u = src + j * along;
                                for (int z = 0; z < 8; z++)
                                    a[z] = {u[2 * z] * tail[std::min(r, fixed)] +
                                                u[2 * z + normal * (d - 1)] *
                                                    tail[std::min(r, d - 1 - fixed)],
                                            u[2 * z + 1] * tail[std::min(r, fixed)] +
                                                u[2 * z + normal * (d - 1) + 1] *
                                                    tail[std::min(r, d - 1 - fixed)]};
                                for (int l = begin; l <= end; l++) {
                                    auto f = vld1q_u8(u + normal * l);
                                    uint16x8_t b[] = {vmovl_u8(vget_low_u8(f)), vmovl_high_u8(f)};
                                    for (int t = 0; t < 2; t++) {
                                        uint32x4_t z[] = {vmovl_u16(vget_low_u16(b[t])),
                                                          vmovl_high_u16(b[t])};
                                        for (int m = 0; m < 2; m++) {
                                            int idx = 4 * t + 2 * m;
                                            auto v = vcvtq_f32_u32(z[m]);
                                            a[idx] = vaddq_f64(
                                                a[idx], vmulq_n_f64(vcvt_f64_f32(vget_low_f32(v)),
                                                                    k[l - fixed]));
                                            a[idx + 1] = vaddq_f64(
                                                a[idx + 1],
                                                vmulq_n_f64(vcvt_high_f64_f32(v), k[l - fixed]));
                                        }
                                    }
                                }
                                for (int z = 0; z < 8; z++)
                                    vst1q_f64(&profile[j + z / 2][2 * (z % 2)], a[z]);
                            }
                            for (; j <= last; j++) {
                                for (int z = 0; z < 4; z++) {
                                    auto *u = src + j * along + z;
                                    double b =
                                        u[0] * tail[std::min(r, fixed)] +
                                        u[(d - 1) * normal] * tail[std::min(r, d - 1 - fixed)];
                                    for (int l = begin; l <= end; l++)
                                        b += u[l * normal] * k[l - fixed];
                                    profile[j][z] = b;
                                }
                            }
                            covered = std::max(covered, j - 1);
                        } else {
                            for (j = std::max(coveredCh[c] + 1, first); j <= last; j++) {
                                auto *u = src + j * along + c;
                                double b = u[0] * tail[std::min(r, fixed)] +
                                           u[(d - 1) * normal] * tail[std::min(r, d - 1 - fixed)];
                                // Vectorize the contiguous dot product. Direct source order
                                // is restored for any near-tie at the eventual pixel.
                                float64x2_t v0 = {}, v1 = {}, v2 = {}, v3 = {};
                                int l = begin;
                                for (; l + 7 <= end; l += 8) {
                                    auto src8 = vld4_u8(u - c + 4 * l).val[c];
                                    auto a = vmovl_u8(src8);
                                    auto r1 = vcvtq_f32_u32(vmovl_u16(vget_low_u16(a))),
                                         r2 = vcvtq_f32_u32(vmovl_high_u16(a));
                                    auto *cf = k + l - fixed;
                                    v0 = vfmaq_f64(v0, vcvt_f64_f32(vget_low_f32(r1)),
                                                   vld1q_f64(cf));
                                    v1 = vfmaq_f64(v1, vcvt_high_f64_f32(r1), vld1q_f64(cf + 2));
                                    v2 = vfmaq_f64(v2, vcvt_f64_f32(vget_low_f32(r2)),
                                                   vld1q_f64(cf + 4));
                                    v3 = vfmaq_f64(v3, vcvt_high_f64_f32(r2), vld1q_f64(cf + 6));
                                }
                                b += vaddvq_f64(vaddq_f64(vaddq_f64(v0, v1), vaddq_f64(v2, v3)));
                                for (; l <= end; l++)
                                    b += u[l * normal] * k[l - fixed];
                                profile[j][c] = b;
                            }
                            coveredCh[c] = last;
                        }
                        v[c] = profile[first][c] * tail[std::min(r, i)] +
                               profile[last][c] * tail[std::min(r, n - 1 - i)];
                        for (int j = first; j <= last; j++)
                            v[c] += k[j - i] * profile[j][c];
                        if (col && std::abs(v[c] - std::floor(v[c]) - .5) < 1e-8) {
                            q.perimeter(src, ss);
                            return;
                        }
                    }
                    out[4 * i + c] = Byte(std::clamp(v[c] + .5, 0., 255.));
                }
            }
            out += 4 * n;
        }
    }
    // Sparse edge evaluation on the analysis grid. Recheck against source
    // only if the residual interval contains a rounding threshold.
    template <int N> void sparse(Spline<N> &grid, const Byte *src, int ss) {
        int r = int(q.kernel.size()) / 2;
        auto *k = q.kernel.data() + r;
        auto *tail = q.tail.data();
        auto *out = q.edges.data();
        for (int side = 0; side < 4; side++) {
            bool col = side >= 2;
            int n = col ? h : w, d = col ? w : h;
            int along = col ? ss : 4, normal = col ? 4 : ss;
            int fixed = (side & 1) ? d - 1 : 0;
            int begin = std::max(0, fixed - r), end = std::min(d - 1, fixed + r);
            int covered[4] = {-1, -1, -1, -1};
            for (int i = 0; i < n; i++) {
                int x = col ? fixed : i, y = col ? i : fixed;
                auto *a = q.phases[y % s].weights.data();
                auto *p = q.rows.data() + 4 * ((y / s + 1) * w + x);
                double v[4] = {128, 128, 128, 128};
                for (int j = 0; j < 8; j++)
                    for (int c = 0; c < 4; c++)
                        v[c] += double(p[j * 4 * w + c]) * a[j];
                for (int c = 0; c < 4; c++) {
                    if (std::abs(v[c] - std::floor(v[c]) - .5) < .001) {
                        if (++edgeQueries > 64 + (w + h) / 16) {
                            denseEdge = true;
                            perimeter(src, ss);
                            return;
                        }
                        double eps;
                        v[c] = grid.eval(x, y, c, eps);
                        if (std::abs(v[c] - std::floor(v[c]) - .5) < eps) {
                            ++edgeDirect;
                            int first = std::max(0, i - r), last = std::min(n - 1, i + r);
                            for (int j = std::max(first, covered[c] + 1); j <= last; ++j) {
                                auto *u = src + j * along + c;
                                double b = u[0] * tail[std::min(r, fixed)] +
                                           u[(d - 1) * normal] * tail[std::min(r, d - 1 - fixed)];
                                double a0 = 0, a1 = 0, a2 = 0, a3 = 0;
                                int t = begin;
                                for (; t + 3 <= end; t += 4) {
                                    a0 = std::fma(k[t - fixed], double(u[t * normal]), a0);
                                    a1 =
                                        std::fma(k[t + 1 - fixed], double(u[(t + 1) * normal]), a1);
                                    a2 =
                                        std::fma(k[t + 2 - fixed], double(u[(t + 2) * normal]), a2);
                                    a3 =
                                        std::fma(k[t + 3 - fixed], double(u[(t + 3) * normal]), a3);
                                }
                                b += (a0 + a1) + (a2 + a3);
                                for (; t <= end; t++)
                                    b += k[t - fixed] * u[t * normal];
                                profile[j][c] = b;
                            }
                            covered[c] = last;
                            v[c] = profile[first][c] * tail[std::min(r, i)] +
                                   profile[last][c] * tail[std::min(r, n - 1 - i)];
                            for (int j = first; j <= last; j++)
                                v[c] += k[j - i] * profile[j][c];
                            if (std::abs(v[c] - std::floor(v[c]) - .5) < 1e-8) {
                                q.perimeter(src, ss);
                                return;
                            }
                        }
                    }
                    out[4 * i + c] = Byte(std::clamp(v[c] + .5, 0., 255.));
                }
            }
            out += 4 * n;
        }
    }
    // Reuse the same knot rows for several adjacent output phases.
    std::vector<std::array<float, 8>> table;
#include "correction.h"
    int refine = 0;
    int budget = 0;
    float threshold;
    __attribute__((noinline)) void fix(Byte *line, int col, int y) {
        if (budget <= 0)
            return;
        budget--;
        double e;
        // Additional fixed-resolution control at sigma 64 only.
        double value = (mode & QUERY) ? query(col / 4, y, col % 4)
                                      : dual->eval(col / 4, y, col % 4, e, refine == 2, mode & 256);
        if (!(mode & 256) && (mode & (PROGRESSIVE | AGAIN)) && srcBudget > 0 &&
            std::abs(value - std::floor(value) - .5) < ((mode & LIGHTER) ? .000002 : .000004)) {
            srcBudget--;
            directCount++;
            if (mode & PROGRESSIVE)
                value = query(col / 4, y, col % 4, true);
            else
                value = dual->eval(col / 4, y, col % 4, e, s >= 16, s >= 16);
        }
        if ((mode & SOURCE) && srcBudget > 0 &&
            std::abs(value - std::floor(value) - .5) < ((mode & STRICT) ? .000010 : .000005)) {
            srcBudget--;
            directCount++;
            value = sourcePoint(col / 4, y, col % 4);
        }
        if ((mode & RETAIN_EDGE) && (col < 4 || col >= 4 * w - 4 || y == 0 || y == h - 1) &&
            edgeQueries < 8 && std::abs(value - std::floor(value) - .5) < .000015) {
            edgeQueries++;
            value = sourcePoint(col / 4, y, col % 4);
        }
        line[col] = Byte(std::clamp(value + .5, 0., 255.));
    }
    template <int P, bool check>
    void packBlock(const float *row, int stride, Byte *out, int ds, int x, int k, int y) {
        F v[P][4] = {};
#pragma clang loop unroll(full)
        for (int j = 0; j < 8; j++) {
            const auto *p = row + j * stride + x;
#pragma clang loop unroll(full)
            for (int a = 0; a < P; a++) {
                auto c = table[k + a][j];
                for (int i = 0; i < 4; i++)
                    v[a][i] = vfmaq_n_f32(v[a][i], vld1q_f32(p + 4 * i), c);
            }
        }
        F maxd = vdupq_n_f32(0.f);
#pragma clang loop unroll(full)
        for (int a = 0; a < P; a++) {
            if (check)
                for (int i = 0; i < 4; i++)
                    maxd = vmaxq_f32(maxd, vabdq_f32(vrndnq_f32(v[a][i]), v[a][i]));
            uint16x4_t p[4];
            for (int i = 0; i < 4; i++)
                p[i] = vmovn_u32(vcvtq_u32_f32(v[a][i] + 128.5f));
            auto lo = vqmovn_u16(vcombine_u16(p[0], p[1]));
            vst1q_u8(out + ds * a + x, vqmovn_high_u16(lo, vcombine_u16(p[2], p[3])));
        }
        if (check && vmaxvq_f32(maxd) >= threshold) {
            for (int a = 0; a < P; a++)
                for (int i = 0; i < 4; i++) {
                    auto d = vabdq_f32(vrndnq_f32(v[a][i]), v[a][i]);
                    if (vmaxvq_f32(d) >= threshold)
                        for (int j = 0; j < 4; j++)
                            if (d[j] >= threshold)
                                fix(out + ds * a, x + 4 * i + j, y + a);
                }
        }
    }
    // Recover the rounded byte and a test for a possible rounding change
    // from a single uniform exponent bin, using Arm SHRN and masked minimum.
    using U = uint32x4_t;
    template <int M>
    __attribute__((noinline)) void checkBlock(const float *row, int stride, Byte *out, int ds,
                                              int x, int k, int y) {
        if (budget <= 0)
            return;
        for (int a = 0; a < M; a++)
            for (int i = 0; i < 16; i++) {
                float v = 0;
                for (int z = 0; z < 8; z++)
                    v = std::fma(row[z * stride + x + i], table[k + a][z], v);
                if (std::abs(v - std::round(v)) >= threshold)
                    fix(out + a * ds, x + i, y + a);
            }
    }
    template <int P, int extra>
    inline __attribute__((always_inline)) void fastBlock(const float *row, int stride, Byte *out,
                                                         int ds, int x, int k, int y) {
        F v[P][4] = {};
#pragma clang loop unroll(full)
        for (int j = 0; j < 8; j++) {
            const auto *p = row + j * stride + x;
#pragma clang loop unroll(full)
            for (int a = 0; a < P; a++) {
                auto c = table[k + a][j];
                for (int i = 0; i < 4; i++)
                    v[a][i] = vfmaq_n_f32(v[a][i], vld1q_f32(p + 4 * i), c);
            }
        }
        // Centered values in [-128,127] move to [256.5,511.5]. The low
        // 15 significand bits are the fractional part (1/32768). A wrap
        // after adding extra captures both sides of the half-byte threshold.
        U best = vdupq_n_u32(32767);
#pragma clang loop unroll(full)
        for (int a = 0; a < P; a++) {
            U u[4];
            for (int i = 0; i < 4; i++) {
                u[i] = vreinterpretq_u32_f32(v[a][i] + 384.5f);
                best = vminq_u32(best, (u[i] + uint32_t(extra)) & vdupq_n_u32(32767u));
            }
            auto lo = vshrn_high_n_u32(vshrn_n_u32(u[0], 15), u[1], 15);
            auto hi = vshrn_high_n_u32(vshrn_n_u32(u[2], 15), u[3], 15);
            vst1q_u8(out + ds * a + x, vmovn_high_u16(vmovn_u16(lo), hi));
        }
        if (__builtin_expect(vminvq_u32(best) <= 2 * extra, 0))
            checkBlock<P>(row, stride, out, ds, x, k, y);
    }
#include "pairs.h"
    template <int P, bool check = false, int extra = -1> void packMany(Byte *dst, int ds) {
        const int pitch = w * 4;
        for (int y = 0; y < h;) {
            int k = y % s;
            int count = std::min(h - y, s - k);
            auto *a = q.rows.data() + size_t(y / s + 1) * pitch;
            auto *b = dst + size_t(y) * ds;
            if constexpr (extra >= 0)
                if ((mode & PAIR) && s == 16 && count == 16 && budget > 0) {
                    if (mode & CENTER)
                        for (int x = 0; x < pitch; x += 4)
                            pair16<true, extra>(a, pitch, b, ds, x, y);
                    else
                        for (int x = 0; x < pitch; x += 4)
                            pair16<false, extra>(a, pitch, b, ds, x, y);
                    y += 16;
                    continue;
                }
            int n = count >= P ? P : 1;
            int x = 0;
            if constexpr (extra >= 0) {
                if (budget <= 0) {
                    for (; x + 16 <= pitch; x += 16) {
                        if (n == P)
                            packBlock<P, false>(a, pitch, b, ds, x, k, y);
                        else
                            packBlock<1, false>(a, pitch, b, ds, x, k, y);
                    }
                }
            }
            if (n == P) {
                for (; x + 16 <= pitch; x += 16) {
                    if constexpr (extra >= 0)
                        fastBlock<P, extra>(a, pitch, b, ds, x, k, y);
                    else
                        packBlock<P, check>(a, pitch, b, ds, x, k, y);
                }
            } else {
                for (; x + 16 <= pitch; x += 16) {
                    if constexpr (extra >= 0)
                        fastBlock<1, extra>(a, pitch, b, ds, x, k, y);
                    else
                        packBlock<1, check>(a, pitch, b, ds, x, k, y);
                }
            }
            for (; x < pitch; x++)
                for (int j = 0; j < n; j++) {
                    float v = 0;
                    for (int m = 0; m < 8; m++)
                        v += a[m * pitch + x] * table[k + j][m];
                    b[j * ds + x] = Byte(std::clamp(v + 128.5f, 0.f, 255.f));
                    if (check && std::abs(std::round(v) - v) >= threshold)
                        fix(b + j * ds, x, y + j);
                }
            y += n;
        }
    }
    void finalize(Byte *dst, int ds, bool edge, int mode) {

        int bytes = w * 4;
        if (mode & 4096) {
            refine = (mode & 512) ? 2 : 1;
            budget = w * h / 1024 + 80;
            if (mode & 2048) {
                threshold = .5f - 3.f / 65536.f;
                packMany<4, true, 1>(dst, ds);
            } else {
                threshold = .5f - 1.f / 65536.f;
                packMany<4, true, 0>(dst, ds);
            }
        } else if (mode & 1024) {
            refine = (mode & 512) ? 2 : 1;
            threshold = .5f - ((mode & 2048) ? .000020f : .000045f);
            budget = w * h / 1024 + 80;
            packMany<4, true>(dst, ds);
        } else if (mode & 128)
            packMany<4>(dst, ds);
        else if (mode & 256)
            packMany<2>(dst, ds);
        else
            for (int i = 0; i < h; i++) {
                auto *p = q.rows.data() + size_t(i / s + 1) * bytes;
                auto *a = q.phases[i % s].weights.data();
                auto *out = dst + size_t(i) * ds;
                int j = bytes & ~31;
                if (j)
                    q.ops.pack(p, bytes, out, j, a);
                for (; j < bytes; j++) {
                    float v = 0;
                    for (int k = 0; k < 8; k++)
                        v += p[k * bytes + j] * a[k];
                    out[j] = Byte(std::clamp(v + 128.5f, 0.f, 255.f));
                }
            }
        if (!edge)
            return;
        auto *e = q.edges.data();
        std::copy_n(e, bytes, dst);
        std::copy_n(e + bytes, bytes, dst + size_t(h - 1) * ds);
        e += 2 * bytes;
        for (int i = 0; i < h; ++i) {
            std::copy_n(e + 4 * i, 4, dst + size_t(i) * ds);
            std::copy_n(e + 4 * h + 4 * i, 4, dst + size_t(i) * ds + bytes - 4);
        }
    }

  public:
    int edgeQueries = 0, edgeDirect = 0;
    bool denseEdge = false;
    int mode;
    void stats(int *p) {
        p[0] = edgeQueries;
        p[1] = directCount + edgeDirect;
        p[2] = denseEdge;
        p[3] = (mode & (4096 | 1024)) ? w * h / 1024 + 80 - budget : 0;
        p[4] = (mode & (4096 | 1024)) && budget == 0;
    }
    Experiment(int W, int H, int sigma, int flags)
        : q(W, H, sigma, flags & QUICK, flags & PROJECT_BOTH, (flags & PAIR) && sigma == 64), w(W),
          h(H), s(q.step), n(q.project_y.size()), py(q.py) {
        if (!(flags & (QUICK | SYMPROJ)) && (flags & 1))
            init();
        table.resize(s);
        for (int i = 0; i < s; i++)
            std::copy_n(q.phases[i].weights.data(), 8, table[i].data());
        profile.resize(std::max(w, h));
        mode = flags;
        mirror();
        if (mode & QUERY)
            prepare(sigma);
        if (mode & FIT)
            refit();
        if (mode & PROGRESSIVE)
            retained.resize(q.rows.size());
        if (mode & 16) {
            if (mode & 32) {
                coarse = std::make_unique<Spline<4>>(w, h, s, sigma, q.blur_x.size(), n);
                coarse->reserve(q.px);
            } else {
                dual = std::make_unique<Spline<6>>(w, h, s, sigma, q.blur_x.size(), n, mode & 16384,
                                                   mode & QUICK, mode & AGAIN);
                dual->reserve(q.px);
            }
        }
    }
    void apply(const Byte *src, int ss, Byte *dst, int ds, double *t = nullptr) {
        image = src;
        srcStride = ss;
        srcBudget = w * h / 32768 + 8;
        directCount = 0;
        edgeQueries = edgeDirect = 0;
        denseEdge = false;
        auto prev = Steady::now();
        auto record = [&](int i) {
            if (t) {
                auto now = Steady::now();
                t[i] = std::chrono::duration<double, std::milli>(now - prev).count();
                prev = now;
            }
        };
        bool edge = !(mode & 2);
        if (mode & 16) {
            if (mode & 32) {
                coarse->reduce(src, ss);
                record(0);
                if (mode & 512)
                    coarse->blur8(q.ops, q.transposed.data(), q.px, py);
                else
                    coarse->blur(q.ops, q.transposed.data(), q.px, py);
                record(1);
            } else {

                dual->reduce(src, ss);
                record(0);
                if (mode & 512)
                    dual->blur8(q.ops, q.transposed.data(), q.px, py);
                else
                    dual->blur(q.ops, q.transposed.data(), q.px, py);
                record(1);
            }
        } else {
            if (mode & SYMPROJ) {
                if (s == 16)
                    symProject<16>(src, ss);
                else
                    symProject<0>(src, ss);
            } else if (mode & 1)
                project(src, ss);
            else
                originalProject(src, ss);
            record(0);
            if (mode & PROJ_Y)
                keep.swap(q.rows);
            const float *rows = (mode & PROJ_Y) ? keep.data() : q.rows.data();
            if (mode & PROJECT_BOTH) {
                if (mode & PROGRESSIVE) {
                    q.rows.swap(retained);
                    rows = retained.data();
                }
                if (mode & BALANCE)
                    blocked(rows);
                else
                    fx<16>(rows, py, aux.data(), q.px, projectX);
                // aux is Y-major. y blur first retains the transpose used in point queries.
                fx<16>(aux.data(), q.px, q.grid.data(), py, q.blur_y);
                fx<16>(q.grid.data(), py, q.transposed.data(), q.px, coarseX);
                // Last result is Y-major, restore X-major for expansion.
                for (int i = 0; i < q.px; i++)
                    for (int j = 0; j < py; j++) {
                        vst1q_f32(keep.data() + 4 * (i * py + j),
                                  vld1q_f32(aux.data() + 4 * (j * q.px + i)));
                        vst1q_f32(q.grid.data() + 4 * (i * py + j),
                                  vld1q_f32(q.transposed.data() + 4 * (j * q.px + i)));
                    }
                q.transposed.swap(q.grid);
            } else if (mode & 8)
                fx<16>(rows, py, q.grid.data(), q.px, q.blur_x);
            else
                q.ops.filter(rows, py, q.grid.data(), q.px, q.blur_x);
            record(1);
            if (mode & PROJECT_BOTH) {
            } else if (mode & 8)
                fx<16>(q.grid.data(), q.px, q.transposed.data(), py, q.blur_y);
            else
                q.ops.filter(q.grid.data(), q.px, q.transposed.data(), py, q.blur_y);
        }
        record(2);
        if ((mode & PAIR) && s == 16) {
            const int full = w / 16;
            auto src = q.transposed.data();
            auto dst = q.rows.data();
            for (int i = 0; i < full; i++) {
                auto a = src + 4 * (i + 1) * py;
                for (int j = 0; j < py; j++) {
                    F v[16];
                    compute<true>(a, py * 4, j * 4, v);
#pragma clang loop unroll(full)
                    for (int k = 0; k < 16; k++)
                        vst1q_f32(dst + 4 * (j * w + i * 16 + k), v[k]);
                }
            }
            if (w % 16) {
                for (int j = 0; j < py; j++) {
                    F v[16];
                    compute<true>(src + 4 * (full + 1) * py, py * 4, j * 4, v);
                    for (int k = 0; k < w % 16; k++)
                        vst1q_f32(dst + 4 * (j * w + full * 16 + k), v[k]);
                }
            }
        } else if (mode & 8)
            fx<16>(q.transposed.data(), py, q.rows.data(), w, q.expand_x);
        else
            q.ops.filter(q.transposed.data(), py, q.rows.data(), w, q.expand_x);
        record(3);
        if (edge) {
            if (mode & 64) {
                if (mode & 32)
                    sparse(*coarse, src, ss);
                else
                    sparse(*dual, src, ss);
            } else if (mode & 4)
                perimeter(src, ss, (mode & 8192) ? .000125 : .001);
            else
                q.perimeter(src, ss);
        }
        record(4);
        finalize(dst, ds, edge, mode);
        record(5);
    }
};
} // namespace hb

// The flags are private. The C ABI accepts only named and tested paths.
extern "C" {
void *build(int w, int h, int s, int id) {
    if (w < 2 || h < 2 || w > 8192 || h > 8192 || s < 16 || s > 96 || s % 16)
        return nullptr;
    const int wide = s >= 32 ? 512 : 0;
    constexpr int project = 1, bare = 2, vectorEdge = 4, filter16 = 8, spline = 16, screen = 64,
                  pack4 = 128, three = 2048, gate = 4096, thin = 8192;
    const int stream = project | pack4 | (s >= 64 ? filter16 : 0);
    const int main = spline | screen | pack4 | wide;
    constexpr int kd = 1 << 15, query = 1 << 16, both = 1 << 17, projY = 1 << 18, quick = 1 << 19,
                  pair = 1 << 20, center = 1 << 21, source = 1 << 22, rim = 1 << 23, fit = 1 << 25,
                  sym = 1 << 26, balance = 1 << 28, prog = 1 << 29, lt = 1 << 30;
    const int pre = stream | query | gate, edge = pre | vectorEdge | thin;
    const int packed = (main ^ screen) | gate | bare;
    const int light = packed | quick;
    const int bothSym = pre | both | bare | fit | sym | pair | center;
    const int balanced = bothSym | balance;
    const int full = light | pair | center;
    const int again = s >= 32 ? (1 << 27) : 0;
    // Keep the list aligned with NEW in run.py.
    const int options[] = {edge | kd,
                           edge,
                           edge | projY,
                           edge | both,
                           pre | both | bare,
                           pre | projY | bare | source,
                           pre | both | bare | fit,
                           pre | both | bare | fit | sym,
                           bothSym,
                           balanced,
                           balanced | three | rim,
                           balanced | prog | three | rim,
                           pre | projY | bare | fit | sym | pair | center,
                           pre | projY | bare | fit | sym | pair | center | three,
                           packed,
                           light,
                           light | pair,
                           full,
                           full | rim,
                           full | again,
                           full | again | lt,
                           full | again | lt | rim,
                           full | again | three | rim,
                           light | again | lt | rim,
                           pre | bare | fit | sym | pair | center,
                           balanced | rim,
                           full | three | rim,
                           pre | projY | bare | fit | sym | pair | center | rim,
                           pre | kd | bare | sym | pair | center,
                           full | again | 256 | rim,
                           full | again | 256 | three | rim,
                           bothSym | three | rim,
                           bothSym | rim};
    if (id >= 29 && s != 64)
        return nullptr;
    if (id < 0 || id >= int(sizeof(options) / sizeof(int)))
        return nullptr;
    try {
        return new hb::Experiment(w, h, s, options[id]);
    } catch (...) {
        return nullptr;
    }
}
void release(void *p) { delete (hb::Experiment *)p; }
void run(void *p, const uint8_t *x, int ss, uint8_t *y, int ds, double *t) {
    ((hb::Experiment *)p)->apply(x, ss, y, ds, t);
}
void counters(void *p, int *x) { ((hb::Experiment *)p)->stats(x); }
}
