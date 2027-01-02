// SPDX-License-Identifier: MIT
#include "area.h"
#include <algorithm>
#include <cmath>
#include <new>

namespace hb {
namespace {
using Weights = std::vector<double>;

// One knot every step pixels. Four guard knots at each end also capture
// the transpose of the interpolation stencil for the clamped input.
int knots(int n, int step) { return (n + step - 2) / step + 9; }
int padded(int n, int step) { return (knots(n, step) + 15) & ~15; }
size_t elements(size_t rows, size_t cols) {
    if (rows > SIZE_MAX / 4 / cols)
        throw std::bad_alloc();
    return rows * 4 * cols;
}

// Fold clamped tails before conversion to float, including when the
// whole filter footprint lies outside the image. Preserve constant DC.
Tap folded(int n, int first, const Weights &weights) {
    auto bound = [n](int i) { return std::clamp(i, 0, n - 1); };
    Tap tap{bound(first), {}};
    Weights values(bound(first + int(weights.size()) - 1) - tap.first + 1);
    double sum = 0;
    for (double v : weights) {
        values[bound(first++) - tap.first] += v;
        sum += v;
    }
    for (double v : values)
        tap.weights.push_back(float(v / sum));
    return tap;
}

// Interpolate the smooth Gaussian, not the source image. The exponential
// factor flattens the Gaussian near the middle of the stencil and reduces
// oscillation in the tails. Renormalize every phase independently.
Weights interpolator(int phase, int step, double sigma) {
    Weights w;
    const double u = double(phase) / step;
    double total = 0;
    for (int j = -3; j <= 4; ++j) {
        double d = (j - u) * step / sigma;
        double a = std::exp(.25 * d * d);
        for (int m = -3; m <= 4; ++m)
            if (j != m)
                a *= (u - m) / (j - m);
        w.push_back(a);
        total += a;
    }
    for (double &v : w)
        v /= total;
    return w;
}

// Sample the discrete Gaussian at knots. A fractional final cell on the
// coarse axis approximates the mass up to the five-sigma truncation point.
Axis gaussian(int n, int count, int origin, int stride, int spacing, double sigma) {
    double support = (std::ceil(5 * sigma) + .5) / spacing;
    int radius = int(std::ceil(support - .5));
    Weights weights;
    for (int i = -radius; i <= radius; ++i) {
        double d = i * spacing / sigma;
        weights.push_back(std::min(1., support + .5 - std::abs(i)) * std::exp(-.5 * d * d));
    }
    Axis axis;
    for (int i = 0; i < count; ++i)
        axis.push_back(folded(n, origin + i * stride - radius, weights));
    return axis;
}
} // namespace

Precision::Precision(int width, int height, double sigma, bool lean, bool both, bool skipX)
    : ops(select_kernels()), w(width), h(height), step(int(sigma / 4)), px(padded(w, step)),
      py(padded(h, step)),
      blur_x((lean || both) ? Axis(knots(w, step))
                            : gaussian(w, knots(w, step), -4 * step, step, 1, sigma)),
      blur_y(lean ? Axis() : gaussian(knots(h, step), knots(h, step), 0, 1, step, sigma)),
      rows(elements(w, py)), grid(lean ? 0 : elements(px, py)), transposed(elements(px, py)) {
    const int r = int(std::ceil(5 * sigma));
    double sum = 0;
    for (int i = -r; i <= r; ++i) {
        kernel.push_back(std::exp(-.5 * (i / sigma) * (i / sigma)));
        sum += kernel.back();
    }
    // tail[d] holds the mass strictly beyond distance d.
    tail.resize(r + 1);
    for (double &v : kernel)
        v /= sum;
    for (int d = r; d > 0; --d)
        tail[d - 1] = tail[d] + kernel[r + d];
    projection.resize(std::max(w, h));
    edges.resize(elements(w + h, 2));
    std::vector<Weights> table;
    for (int i = 0; i < step; ++i) {
        table.push_back(interpolator(i, step, sigma));
        phases.push_back(folded(8, 0, table.back()));
    }
    if (!skipX)
        for (int i = 0; i < w; ++i)
            expand_x.push_back({i / step + 1, phases[i % step].weights});

    if (lean) {
        project_y.resize(knots(h, step));
        return;
    }
    // Transpose the interpolation matrix: each sample distributes its
    // value across eight adjacent knots, instead of averaging into a box.
    Weights weights;
    for (int d = 1 - 4 * step; d < 4 * step; ++d) {
        int q = int(std::floor(double(d) / step));
        weights.push_back(table[d - q * step][3 - q]);
    }
    for (int i = 0; i < knots(h, step); ++i)
        project_y.push_back(folded(h, (i - 8) * step + 1, weights));
}

// At a clamped boundary a single pixel can carry half the Gaussian's
// mass. Resolve uncertain rounding there against the original samples.
// Project only the runs needed by such pixels; overlapping intervals share
// work. The cache and saved output also make the in-place case safe.
void Precision::perimeter(const uint8_t *src, size_t ss) {
    const int bytes = 4 * w;
    const int r = int(kernel.size()) / 2;
    auto *out = edges.data();
    for (int side = 0; side < 4; ++side) {
        const bool column = side >= 2;
        const int n = column ? h : w, depth = column ? w : h;
        const int fixed = side % 2 ? depth - 1 : 0;
        const size_t along = column ? ss : 4, normal = column ? 4 : ss;
        const int begin = std::max(0, fixed - r), end = std::min(depth - 1, fixed + r);
        for (int c = 0; c < 4; ++c) {
            int covered = -1;
            for (int i = 0; i < n; ++i) {
                const int x = column ? fixed : i, y = column ? i : fixed;
                const float *p = rows.data() + size_t(y / step + 1) * bytes + 4 * x + c;
                const auto &weights = phases[y % step].weights;
                double v = 128.;
                for (size_t k = 0; k < 8; ++k)
                    v += double(p[k * bytes]) * weights[k];
                if (std::abs(v - std::floor(v) - .5) < .001) {
                    int first = std::max(0, i - r), last = std::min(n - 1, i + r);
                    for (int j = std::max(covered + 1, first); j <= last; ++j) {
                        const auto *line = src + along * j + c;
                        double value =
                            line[0] * tail[std::min(r, fixed)] +
                            line[normal * (depth - 1)] * tail[std::min(r, depth - 1 - fixed)];
                        for (int k = begin; k <= end; ++k)
                            value += kernel[r + k - fixed] * line[normal * k];
                        projection[j] = value;
                    }
                    covered = last;
                    v = projection[first] * tail[std::min(r, i)] +
                        projection[last] * tail[std::min(r, n - 1 - i)];
                    for (int j = first; j <= last; ++j)
                        v += kernel[r + j - i] * projection[j];
                }
                out[4 * i + c] = uint8_t(std::clamp(v + .5, 0., 255.));
            }
        }
        out += 4 * n;
    }
}

void Precision::apply(const uint8_t *src, size_t ss, uint8_t *dst, size_t ds) {
    const int bytes = w * 4;
    for (size_t i = 0; i < project_y.size(); ++i) {
        const auto &tap = project_y[i];
        const uint8_t *p = src + size_t(tap.first) * ss;
        float *out = rows.data() + i * 4;
        int j = ops.project ? bytes & ~31 : 0;
        if (j)
            ops.project(p, ss, out, py, j, tap);
        for (; j < bytes; ++j) {
            float v = 0;
            for (size_t k = 0; k < tap.weights.size(); ++k)
                v += tap.weights[k] * (float(p[k * ss + j]) - 128.f);
            out[4 * size_t(j / 4) * py + j % 4] = v;
        }
    }

    // Each pass writes transposed output. Padded columns never contribute
    // to a logical output. Reuse the input scratch for reconstructed rows.
    ops.filter(rows.data(), py, grid.data(), px, blur_x);
    ops.filter(grid.data(), px, transposed.data(), py, blur_y);
    ops.filter(transposed.data(), py, rows.data(), w, expand_x);
    perimeter(src, ss);
    for (int i = 0; i < h; ++i) {
        const float *p = rows.data() + size_t(i / step + 1) * bytes;
        const float *weights = phases[i % step].weights.data();
        uint8_t *out = dst + size_t(i) * ds;
        int j = ops.pack ? bytes & ~31 : 0;
        if (j)
            ops.pack(p, bytes, out, j, weights);
        for (; j < bytes; ++j) {
            float v = 0;
            for (size_t k = 0; k < 8; ++k)
                v += p[k * bytes + j] * weights[k];
            out[j] = uint8_t(std::clamp(v + 128.5f, 0.f, 255.f));
        }
    }
    const uint8_t *edge = edges.data();
    std::copy_n(edge, bytes, dst);
    std::copy_n(edge + bytes, bytes, dst + size_t(h - 1) * ds);
    edge += 2 * size_t(bytes);
    for (int i = 0; i < h; ++i) {
        std::copy_n(edge + 4 * i, 4, dst + size_t(i) * ds);
        std::copy_n(edge + 4 * h + 4 * i, 4, dst + size_t(i) * ds + bytes - 4);
    }
}
} // namespace hb
