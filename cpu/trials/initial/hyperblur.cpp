// SPDX-License-Identifier: MIT
#include "hyperblur.h"
#include "pixels.h"
#include "area.h"
#include <memory>
#include <algorithm>
#include <limits>
#include <new>
#include <vector>

namespace {
using namespace pixels;
using std::clamp;
using std::max;
using std::min;
using Row = std::vector<Color>;

int grid_step(double sigma) {
    if (sigma < 16)
        return 1;
    if (sigma < 32)
        return 4;
    if (sigma < 64)
        return 8;
    if (sigma < 128)
        return 16;
    return 32;
}

Color spline(float t) {
    float a = 1 - t;
    Color b{{a * a * a, 4 - 6 * t * t + 3 * t * t * t, 4 - 6 * a * a + 3 * a * a * a, t * t * t}};
    for (float &v : b.v)
        v /= 6.f;
    return b;
}

// Equal mass in all four residues. The adjustment along each phase's
// centered square preserves that mass while restoring the target variance.
std::vector<float> residual(double sigma, int t) {
    const int radius = int(std::ceil(4 * sigma / t));
    const double variance = sigma * sigma / (t * t) - 5. / 12 + 1. / (12 * t * t);
    double mass[4] = {}, moment[4] = {}, second = 0, spread = 0;
    std::vector<double> q(radius + 1), delta(radius + 1);
    for (int i = -radius; i <= radius; i++) {
        double weight = std::exp(-.5 * i * i / variance);
        int k = (i + 4 * radius) % 4;
        mass[k] += weight;
        moment[k] += weight * i * i;
    }
    for (int i = 0; i <= radius; i++) {
        q[i] = std::exp(-.5 * i * i / variance) / (4 * mass[i % 4]);
        delta[i] = i * i - moment[i % 4] / mass[i % 4];
        double weight = q[i] * (i ? 2 : 1);
        second += weight * i * i;
        spread += weight * delta[i] * delta[i];
    }
    std::vector<float> taps(radius + 1);
    for (int i = 0; i <= radius; i++)
        taps[i] = float(q[i] * (1 + (variance - second) / spread * delta[i]));
    return taps;
}

std::vector<float> gaussian(double sigma) {
    int radius = int(std::ceil(4 * sigma));
    std::vector<float> taps(radius + 1);
    double sum = 1;
    taps[0] = 1;
    for (int i = 1; i <= radius; i++) {
        double x = i / sigma;
        double w = std::exp(-.5 * x * x);
        taps[i] = float(w);
        sum += 2 * w;
    }
    for (auto &tap : taps)
        tap = float(tap / sum);
    return taps;
}

bool valid_stride(size_t row, int height, size_t stride) {
    const auto limit = size_t(std::numeric_limits<ptrdiff_t>::max());
    return row <= limit && stride >= row && stride <= limit &&
           size_t(height - 1) <= (limit - row) / stride;
}

bool valid_dimensions(int w, int h) {
    return w > 0 && h > 0 && w <= INT32_MAX / 4 && h <= INT32_MAX / 4 && w <= INT32_MAX / h;
}

bool valid_buffers(int w, int h, const uint8_t *src, size_t ss, uint8_t *dst, size_t ds) {
    const size_t row = 4 * size_t(w);
    return src && dst && (src != dst || ss == ds) && valid_stride(row, h, ss) &&
           valid_stride(row, h, ds);
}
} // namespace

struct hyperblur_plan {
    int width, height, step;
    size_t nx = 0, ny = 0;
    std::vector<float> taps;
    Row tiles, scratch, vertical, weights;

    std::unique_ptr<hb::Area> area;
    std::unique_ptr<hb::Precision> precise;

    hyperblur_plan(int w, int h, double sigma, hyperblur_mode mode)
        : width(w), height(h), step(grid_step(sigma)) {
        if (sigma < .01)
            return; // Off-center weights round to zero in FP32.
        if (step == 1) {
            taps = gaussian(sigma);
            scratch.resize(size_t(w) * h);
            return;
        }
        if (mode == HYPERBLUR_PRECISE) {
            precise = std::make_unique<hb::Precision>(w, h, sigma);
            return;
        }
        if (mode != HYPERBLUR_FITTED) {
            const bool fast = mode == HYPERBLUR_FAST;
            const int t = fast && sigma >= 48 && sigma < 64 ? 16 : step;
            const int u = fast && sigma >= 96 ? 32 : t;
            area = std::make_unique<hb::Area>(w, h, t, u, sigma);
            return;
        }
        nx = (w + step - 1) / step + 4;
        ny = (h + step - 1) / step + 4;
        taps = residual(sigma, step);
        tiles.resize(nx * ny);
        scratch.resize(nx * ny);
        vertical.resize(nx);
        for (int i = 0; i < step; i++)
            weights.push_back(spline((i + .5f) / step));
    }

    void small(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds) {
        const int radius = int(taps.size()) - 1;
        for (int y = 0; y < height; y++) {
            auto p = src + y * ss;
            for (int x = 0; x < width; x++) {
                auto v = load(p + 4 * x) * taps[0];
                for (int k = 1; k <= radius; k++) {
                    auto l = load(p + 4 * max(0, x - k));
                    auto r = load(p + 4 * min(width - 1, x + k));
                    v = v + (l + r) * taps[k];
                }
                scratch[size_t(y) * width + x] = v;
            }
        }
        for (int y = 0; y < height; y++) {
            auto p = dst + y * ds;
            for (int x = 0; x < width; x++) {
                auto v = scratch[size_t(y) * width + x] * taps[0];
                for (int k = 1; k <= radius; k++) {
                    auto top = scratch[size_t(max(0, y - k)) * width + x];
                    auto bottom = scratch[size_t(min(height - 1, y + k)) * width + x];
                    v = v + (top + bottom) * taps[k];
                }
                for (int c = 0; c < 4; c++)
                    p[4 * x + c] = uint8_t(clamp(v.v[c] + .5f, 0.f, 255.f));
            }
        }
    }

    // Partially covered cells include repetitions of the last source pixel.
    // In the two guard cells an entirely clamped axis needs just one sample.
    Color boundary(const uint8_t *src, size_t stride, int x, int y) const {
        int dx = (x < 0 || x >= width) ? 1 : step;
        int dy = (y < 0 || y >= height) ? 1 : step;
        Color sum{};
        for (int j = 0; j < dy; j++) {
            auto row = src + clamp(y + j, 0, height - 1) * stride;
            for (int i = 0; i < dx; i++)
                sum = sum + load(row + 4 * clamp(x + i, 0, width - 1));
        }
        return sum * (1.f / (dx * dy));
    }

    void filter() {
        for (size_t j = 0; j < ny; j++) {
            auto row = tiles.data() + j * nx;
            for (size_t i = 0; i < nx; i++) {
                Color v = row[i] * taps[0];
                for (size_t k = 1; k < taps.size(); k++)
                    v = v + (row[i > k ? i - k : 0] + row[min(nx - 1, i + k)]) * taps[k];
                scratch[j * nx + i] = v;
            }
        }
        for (size_t j = 0; j < ny; j++) {
            for (size_t i = 0; i < nx; i++) {
                Color v = scratch[j * nx + i] * taps[0];
                for (size_t k = 1; k < taps.size(); k++)
                    v = v + (scratch[(j > k ? j - k : 0) * nx + i] +
                             scratch[min(ny - 1, j + k) * nx + i]) *
                                taps[k];
                tiles[j * nx + i] = v;
            }
        }
    }

    template <int T> void wide(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds) {
        for (size_t j = 0; j < ny; j++) {
            int y = (int(j) - 2) * T;
            for (size_t i = 0; i < nx; i++) {
                int x = (int(i) - 2) * T;
                tiles[j * nx + i] = (x < 0 || y < 0 || x + T > width || y + T > height)
                                        ? boundary(src, ss, x, y)
                                        : average<T>(src + y * ss + 4 * x, ss);
            }
        }
        filter();
        // The curvature correction preserves the discrete mean of the
        // horizontal cubic over each half-cell before knot quantization.
        constexpr int N = T / 2;
        constexpr float c = float(1. / 48 + 1. / (24 * T * T));
        for (int y = 0; y < height; y++) {
            int j = y + N;
            auto row = tiles.data() + (j / T) * nx;
            auto b = weights[j % T].v;
            auto z = vertical.data();
            for (size_t i = 0; i < nx; i++)
                z[i] = row[i] * b[0] + row[i + nx] * b[1] + row[i + 2 * nx] * b[2] +
                       row[i + 3 * nx] * b[3];
            auto start =
                knot((z[0] + z[3]) * (1.f / 48 - c / 2) + (z[1] + z[2]) * (23.f / 48 + c / 2));
            for (int x = 0; x < width; x += T, z++) {
                auto mid = knot((z[1] + z[3]) * (1.f / 6 - c) + z[2] * (2.f / 3 + 2 * c));
                auto end =
                    knot((z[1] + z[4]) * (1.f / 48 - c / 2) + (z[2] + z[3]) * (23.f / 48 + c / 2));
                auto out = dst + y * ds + 4 * x;
                uint8_t tail[4 * T];
                auto p = x + T <= width ? out : tail;
                ramp<N>(p, start, mid);
                ramp<N>(p + 4 * N, mid, end);
                if (p == tail)
                    std::memcpy(out, tail, 4 * (width - x));
                start = end;
            }
        }
    }
};

extern "C" {
hyperblur_status hyperblur_plan_create(int width, int height, double sigma, hyperblur_plan **out) {
    return hyperblur_plan_create_ex(width, height, sigma, HYPERBLUR_DEFAULT, out);
}

const char *hyperblur_plan_backend(const hyperblur_plan *p) {
    if (!p)
        return nullptr;
    if (p->precise)
        return p->precise->backend();
    if (p->area)
        return p->area->backend();
    if (p->taps.empty())
        return "copy";
    return p->step == 1 ? "direct" : "fitted";
}

hyperblur_status hyperblur_plan_create_ex(int width, int height, double sigma, hyperblur_mode mode,
                                          hyperblur_plan **out) {
    if (!out)
        return HYPERBLUR_INVALID_ARGUMENT;
    *out = nullptr;
    if (mode != HYPERBLUR_DEFAULT && mode != HYPERBLUR_FAST && mode != HYPERBLUR_FITTED &&
        mode != HYPERBLUR_PRECISE)
        return HYPERBLUR_INVALID_ARGUMENT;
    if (!valid_dimensions(width, height) || !std::isfinite(sigma) || sigma < 0 || sigma > 1024)
        return HYPERBLUR_INVALID_ARGUMENT;
    try {
        *out = new hyperblur_plan(width, height, sigma, mode);
    } catch (...) {
        return HYPERBLUR_OUT_OF_MEMORY;
    }
    return HYPERBLUR_OK;
}

hyperblur_status hyperblur_apply(hyperblur_plan *p, const uint8_t *src, size_t ss, uint8_t *dst,
                                 size_t ds) {
    if (!p || !valid_buffers(p->width, p->height, src, ss, dst, ds))
        return HYPERBLUR_INVALID_ARGUMENT;
    if (p->precise) {
        p->precise->apply(src, ss, dst, ds);
    } else if (p->area) {
        p->area->apply(src, ss, dst, ds);
    } else if (p->taps.empty()) {
        const size_t row = 4 * size_t(p->width);
        if (src != dst)
            for (int y = 0; y < p->height; y++)
                std::memcpy(dst + y * ds, src + y * ss, row);
    } else {
        switch (p->step) {
        case 1:
            p->small(src, ss, dst, ds);
            break;
        case 4:
            p->wide<4>(src, ss, dst, ds);
            break;
        case 8:
            p->wide<8>(src, ss, dst, ds);
            break;
        case 16:
            p->wide<16>(src, ss, dst, ds);
            break;
        case 32:
            p->wide<32>(src, ss, dst, ds);
            break;
        }
    }
    return HYPERBLUR_OK;
}

void hyperblur_plan_destroy(hyperblur_plan *plan) { delete plan; }

hyperblur_status hyperblur_rgba8(int w, int h, double sigma, const uint8_t *src, size_t ss,
                                 uint8_t *dst, size_t ds) {
    if (!valid_dimensions(w, h) || !valid_buffers(w, h, src, ss, dst, ds))
        return HYPERBLUR_INVALID_ARGUMENT;
    hyperblur_plan *p = nullptr;
    auto status = hyperblur_plan_create(w, h, sigma, &p);
    if (status == HYPERBLUR_OK)
        status = hyperblur_apply(p, src, ss, dst, ds);
    hyperblur_plan_destroy(p);
    return status;
}

const char *hyperblur_status_string(hyperblur_status status) {
    switch (status) {
    case HYPERBLUR_OK:
        return "success";
    case HYPERBLUR_INVALID_ARGUMENT:
        return "invalid dimensions, sigma, mode, pointer or stride";
    case HYPERBLUR_OUT_OF_MEMORY:
        return "unable to allocate blur workspace";
    default:
        return "unknown HyperBlur status";
    }
}
}
