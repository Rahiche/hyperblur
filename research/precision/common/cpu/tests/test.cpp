// SPDX-License-Identifier: MIT
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <hyperblur.h>
#include <limits>
#include <vector>

#define CHECK(expr)                                                                                \
    do {                                                                                           \
        if (!(expr)) {                                                                             \
            std::fprintf(stderr, "line %d failed: %s\n", __LINE__, #expr);                         \
            std::exit(1);                                                                          \
        }                                                                                          \
    } while (false)

using Bytes = std::vector<uint8_t>;

static void errors() {
    hyperblur_plan *p = nullptr;
    for (double s : {-1., 1024.01, std::numeric_limits<double>::infinity(),
                     std::numeric_limits<double>::quiet_NaN()}) {
        CHECK(hyperblur_plan_create(3, 2, s, &p) == HYPERBLUR_INVALID_ARGUMENT);
        CHECK(!p);
    }
    CHECK(!hyperblur_plan_backend(nullptr));
    CHECK(hyperblur_plan_create_ex(3, 2, 16, 99, &p) == HYPERBLUR_INVALID_ARGUMENT && !p);
    CHECK(hyperblur_plan_create(3, 2, 16, nullptr) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_plan_create(-2, 2, 16, &p) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_plan_create(2, 0, 16, &p) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_plan_create(INT32_MAX, 3, 1, &p) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_plan_create(65536, 65536, 64, &p) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_plan_create(3, 2, 16, &p) == HYPERBLUR_OK);
    uint8_t a[24] = {}, b[24] = {};
    CHECK(hyperblur_rgba8(3, 2, 1.0, a, 11, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_rgba8(3, 2, 0, nullptr, 12, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_rgba8(0, 0, 0, a, 0, b, 0) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(nullptr, a, 12, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, nullptr, 12, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, a, 12, nullptr, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, a, 11, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, a, 12, b, 11) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, a, 12, a, 13) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_apply(p, a, SIZE_MAX, b, 12) == HYPERBLUR_INVALID_ARGUMENT);
    CHECK(hyperblur_status_string(HYPERBLUR_OUT_OF_MEMORY)[0] != 0);
    hyperblur_plan_destroy(p);
    hyperblur_plan_destroy(nullptr);
}

// The reference adapter from the 300-photo study generated these FNV-1a
// hashes using its f4, f8, f8, f16, f16 settings, with contraction disabled.
static void parity() {
    const int w = 1344, h = 864;
    Bytes a(w * h * 4), out(a.size());
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++)
            for (int c = 0; c < 4; c++) {
                int t = x * (13 + 3 * c) + y * (5 + 7 * c) + (x / 109) * 113 + (y / 77) * 63;
                a[4 * (y * w + x) + c] = uint8_t(t ^ (x * y + c * 17));
            }
    struct Golden {
        int sigma;
        uint64_t hash;
    };
    for (auto g : {Golden{16, 0x451446c754faaa0aULL}, Golden{32, 0xa1713e9bcc1107cdULL},
                   Golden{48, 0x076798bd748fff59ULL}, Golden{64, 0xfa5d2c4a9a80b187ULL},
                   Golden{96, 0x52dc843f14e32a34ULL}}) {
        hyperblur_plan *p = nullptr;
        CHECK(hyperblur_plan_create_ex(w, h, g.sigma, HYPERBLUR_FITTED, &p) == 0);
        CHECK(!std::strcmp(hyperblur_plan_backend(p), "fitted"));
        CHECK(hyperblur_apply(p, a.data(), 4 * w, out.data(), 4 * w) == 0);
        hyperblur_plan_destroy(p);
        uint64_t hash = 14695981039346656037ULL;
        for (uint8_t b : out)
            hash = (hash ^ b) * 1099511628211ULL;
        CHECK(hash == g.hash);
    }
}

static void layout(int w, int h, double s, hyperblur_mode mode = HYPERBLUR_DEFAULT) {
    const int row = 4 * w, ss = row + 5, ds = row + 13;
    Bytes a(ss * h + 1, 0xd1), b(ds * h + 3, 0xcc);
    auto src = a.data() + 1;
    auto dst = b.data() + 3;
    for (int y = 0; y < h; y++)
        for (int i = 0; i < row; i++)
            src[y * ss + i] = uint8_t((i * 19 + y * 3) ^ (i * y));
    Bytes before = a;
    hyperblur_plan *p = nullptr;
    CHECK(hyperblur_plan_create_ex(w, h, s, mode, &p) == 0);
    CHECK(hyperblur_apply(p, src, ss, dst, ds) == 0);
    CHECK(a == before);
    CHECK(hyperblur_apply(p, src, ss, src, ss) == 0);
    for (int y = 0; y < h; y++) {
        CHECK(std::memcmp(src + y * ss, dst + y * ds, row) == 0);
        if (s == 0)
            CHECK(!std::memcmp(dst + y * ds, before.data() + 1 + y * ss, row));
        for (int i = row; i < ss; i++)
            CHECK(src[y * ss + i] == 0xd1);
        for (int i = row; i < ds; i++)
            CHECK(dst[y * ds + i] == 0xcc);
    }
    CHECK(b[0] == 0xcc && b[1] == 0xcc && b[2] == 0xcc && a[0] == 0xd1);
    // Reusing the same plan must not retain samples from the previous frame.
    const uint8_t color[] = {255, 19, 0, 127};
    for (int y = 0; y < h; y++)
        for (int i = 0; i < row; i++)
            src[y * ss + i] = color[i % 4];
    CHECK(hyperblur_apply(p, src, ss, dst, ds) == 0);
    for (int y = 0; y < h; y++)
        CHECK(!std::memcmp(src + y * ss, dst + y * ds, row));
    hyperblur_plan_destroy(p);
}

// Test both axes and the actual outermost source pixel against an independent
// discrete Gaussian. A separable step is cheap enough to check every output.
static void quality(double s, hyperblur_mode mode = HYPERBLUR_DEFAULT) {
    constexpr int w = 257, h = 131;
    Bytes a(w * h * 4), b(a.size());
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            int n = 4 * (w * y + x);
            a[n] = x >= 119 ? 255 : 0;
            a[n + 1] = y >= 67 ? 255 : 0;
            a[n + 2] = x == 0 ? 255 : 0;
            a[n + 3] = y == h - 1 ? 255 : 0;
        }
    hyperblur_plan *p = nullptr;
    CHECK(hyperblur_plan_create_ex(w, h, s, mode, &p) == 0);
    const char *name = hyperblur_plan_backend(p);
    CHECK(name != nullptr);
    if (mode == HYPERBLUR_PRECISE && s >= 16)
        CHECK(!std::strncmp(name, "precise-", 8));
    else if (mode != HYPERBLUR_FITTED && s >= 16)
        CHECK(!std::strncmp(name, "area-", 5));
    CHECK(hyperblur_apply(p, a.data(), 4 * w, b.data(), 4 * w) == 0);
    hyperblur_plan_destroy(p);
    if (mode == HYPERBLUR_DEFAULT) {
        Bytes one(b.size());
        CHECK(hyperblur_rgba8(w, h, s, a.data(), 4 * w, one.data(), 4 * w) == 0);
        CHECK(one == b);
    }
    int radius = int(std::ceil(5 * s));
    std::vector<double> g(2 * radius + 1);
    double total = 0;
    for (int k = -radius; k <= radius; k++) {
        g[k + radius] = std::exp(-.5 * k * k / (s * s));
        total += g[k + radius];
    }
    double worst = 0;
    for (int c = 0; c < 4; c++) {
        int len = c % 2 ? h : w;
        std::vector<double> reference(len);
        for (int i = 0; i < len; i++)
            for (int k = -radius; k <= radius; k++) {
                int coord = std::clamp(i + k, 0, len - 1);
                reference[i] += a[4 * coord * (c % 2 ? w : 1) + c] * g[k + radius] / total;
            }
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
                worst =
                    std::max(worst, std::abs(reference[c % 2 ? y : x] - b[4 * (y * w + x) + c]));
    }
    std::printf("%s sigma %.3f  max channel error %.4f\n", name, s, worst);
    CHECK(worst < (s < 16 ? .55 : mode == HYPERBLUR_PRECISE ? .501 : mode == HYPERBLUR_FAST ? 2.5 : 1.5));
}

// Independent FP64 oracle for a nonseparable texture, including odd strides
// in the SIMD row tail and a fractional sigma between benchmark strengths.
static void precision_texture(double sigma) {
    constexpr int w = 97, h = 65, stride = w * 4 + 1;
    Bytes src(h * stride), dst(src.size());
    for (int i = 0; i < h * stride; ++i)
        src[i] = uint8_t((i * 71) ^ (i / 11) ^ (i * i));
    hyperblur_plan *plan = nullptr;
    CHECK(hyperblur_plan_create_ex(w, h, sigma, HYPERBLUR_PRECISE, &plan) == 0);
    CHECK(hyperblur_apply(plan, src.data(), stride, dst.data(), stride) == 0);
    hyperblur_plan_destroy(plan);

    const int r = int(std::ceil(5 * sigma));
    std::vector<double> kernel(2 * r + 1), line(src.size());
    double sum = 0;
    for (int k = -r; k <= r; ++k) {
        kernel[k + r] = std::exp(-.5 * k * k / (sigma * sigma));
        sum += kernel[k + r];
    }
    for (int y = 0; y < h; ++y)
        for (int i = 0; i < w * 4; ++i)
            for (int k = -r; k <= r; ++k)
                line[y * stride + i] +=
                    src[std::clamp(y + k, 0, h - 1) * stride + i] * kernel[k + r] / sum;
    for (int y = 0; y < h; ++y)
        for (int i = 0; i < w * 4; ++i) {
            double value = 0;
            for (int k = -r; k <= r; ++k)
                value += line[y * stride + 4 * std::clamp(i / 4 + k, 0, w - 1) + i % 4] *
                         kernel[k + r] / sum;
            const bool edge = y == 0 || y == h - 1 || i / 4 == 0 || i / 4 == w - 1;
            CHECK(std::abs(value - dst[y * stride + i]) < (edge ? .500000001 : .501));
        }
}

int main() {
    for (double s : {16., 23.5, 32., 48., 64., 96.})
        precision_texture(s);
    errors();
    parity();
    for (double s : {0., .001, .5, 2.75, 15.9, 16., 23.5, 31.99, 32., 48., 57.25, 64., 94.3, 96.,
                     128., 173., 1024.}) {
        layout(1, 1, s, HYPERBLUR_PRECISE);
        layout(1, 31, s, HYPERBLUR_PRECISE);
        layout(77, 1, s, HYPERBLUR_PRECISE);
        layout(37, 63, s, HYPERBLUR_PRECISE);
        layout(128, 67, s, HYPERBLUR_PRECISE);
        layout(1, 1, s);
        layout(1, 31, s);
        layout(77, 1, s);
        layout(37, 63, s);
        layout(128, 67, s);
        if (s >= 16) {
            for (int width : {2, 3, 7, 8, 9, 15, 16, 17, 31, 32, 33, 131})
                layout(width, 39, s, HYPERBLUR_FAST);
            quality(s, HYPERBLUR_PRECISE);
            quality(s, HYPERBLUR_FAST);
            quality(s, HYPERBLUR_FITTED);
            layout(37, 63, s, HYPERBLUR_FITTED);
        }
        if (s >= .5)
            quality(s);
    }
}
