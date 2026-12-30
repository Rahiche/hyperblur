#pragma once
// Shared constants, procedural inputs and a scalar per-pixel reference.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <numeric>
#include <random>
#include <stdexcept>
#include <vector>

namespace study {
constexpr int W = 3840, H = 2160, X = (W + 31) / 32 + 4, Y = (H + 31) / 32 + 4;
constexpr int FRAMES = 4, BATCH = 12, ROUNDS = 11;
struct Definition {
  const char *name;
  int n;
  int table[12][13];
};
#include "tables.inc"
constexpr int N = sizeof(definitions) / sizeof(*definitions);
struct Bank {
  // Pairs of adjacent taps, offset then weight. Last one is a singleton.
  float taps[12][12][2]{};
  float slice[256]{};
  explicit Bank(const Definition &d) {
    for (int z = 0; z < d.n; ++z) {
      auto w = d.table[z] + 1;
      for (int j = 0; j < 12; ++j) {
        int i = 2 * j - 11;
        double a = w[std::abs(i)], b = i == 11 ? 0 : w[std::abs(i + 1)];
        taps[z][j][0] = float(i + (a + b ? b / (a + b) : 0));
        taps[z][j][1] = float((a + b) / (1 << 24));
      }
    }
    for (int i = 0; i < 256; ++i) {
      double s = 48 + 56. * i / 255, v = (s * s / 1024 - .25) * (1 << 24);
      int k = 0;
      while (k + 2 < d.n && d.table[k + 1][0] < v)
        ++k;
      double t = (v - d.table[k][0]) / (d.table[k + 1][0] - d.table[k][0]);
      slice[i] = float((k + t + .5) / d.n);
    }
  }
};
struct Input {
  std::vector<uint8_t> rgba = std::vector<uint8_t>(W * H * 4);
  std::vector<uint8_t> scale = std::vector<uint8_t>(W * H);
  explicit Input(int phase) {
    // Hard edges, changing horizontal bands and a diagonal. Checker
    // and single-pixel line features exercise the two reductions.
    for (int y = 0; y < H; ++y)
      for (int x = 0; x < W; ++x) {
        int j = y * W + x, u = x + phase * 7, v = y + phase * 5;
        rgba[4 * j] = ((u / 257 + v / 313) & 1) ? 255 : 0;
        rgba[4 * j + 1] =
            ((u + v) / 431) & 1 ? 236 : (((u & 31) == 0) ? 255 : 9);
        rgba[4 * j + 2] =
            ((v / 151) & 1) ? (u % 227) : (((u / 2 + v / 2) & 1) ? 255 : 0);
        rgba[4 * j + 3] = 255;
        int r = (x * 512 / W + y / 29 + phase * 9) & 511;
        scale[j] = uint8_t(std::min(r, 511 - r));
      }
  }
};
struct Task {
  int index, dense, stage;
};
static std::vector<Task> schedule(int round) {
  std::vector<Task> a;
  for (int i = 0; i < N; ++i)
    for (int dense = 0; dense < 2; ++dense)
      for (int stage = 0; stage < 3; ++stage)
        if (stage != 0 || dense == 0)
          a.push_back({i, dense, stage});
  std::mt19937 seed(1717 + round);
  std::shuffle(a.begin(), a.end(), seed);
  return a;
}
using V = std::array<double, 3>;
using Field = std::array<V, X * Y>;
using Taps = std::array<double, 23>;
static Taps direct(int code) {
  double s = 48. + 56. * code / 255., target = s * s / 1024 - .25, lo = 0,
         hi = 1;
  Taps w;
  for (int it = 0; it < 52; ++it) {
    double a = (lo + hi) / 2, z[4] = {}, m = 0;
    for (int i = -11; i <= 11; ++i) {
      w[i + 11] = std::exp(-a * i * i);
      z[(i + 12) % 4] += w[i + 11];
    }
    for (int i = -11; i <= 11; ++i) {
      w[i + 11] /= 4 * z[(i + 12) % 4];
      m += i * i * w[i + 11];
    }
    if (m > target)
      lo = a;
    else
      hi = a;
  }
  return w;
}
// Exact scalar reference on the same grid. Sample output pixel centers.
static V reference(const Field &field, int x, int y, const Taps &w) {
  double u = (x + .5) / 32. + 1.5, v = (y + .5) / 32. + 1.5;
  int x0 = int(u), y0 = int(v);
  V c{};
  for (int b = 0; b < 2; ++b)
    for (int a = 0; a < 2; ++a) {
      double s = (a ? u - x0 : 1 - u + x0) * (b ? v - y0 : 1 - v + y0);
      for (int j = -11; j <= 11; ++j)
        for (int i = -11; i <= 11; ++i) {
          int idx = std::clamp(y0 + b + j, 0, Y - 1) * X +
                    std::clamp(x0 + a + i, 0, X - 1);
          for (int k = 0; k < 3; k++)
            c[k] += s * w[i + 11] * w[j + 11] * field[idx][k];
        }
    }
  return c;
}
struct Probe {
  static constexpr int count = 4096;
  std::vector<int> indices;
  std::vector<V> values;
  Probe(const Field &f, int phase) {
    std::mt19937 rng(2121 + phase);
    std::array<Taps, 256> weights;
    for (int k = 0; k < 256; k++)
      weights[k] = direct(k);
    std::array<bool, 256> used{};
    for (int j = 0; j < count; ++j) {
      int x = rng() % W, y = rng() % H;
      int r = (x * 512 / W + y / 29 + phase * 9) & 511,
          c = std::min(r, 511 - r);
      used[c] = true;
      indices.push_back(y * W + x);
      values.push_back(reference(f, x, y, weights[c]));
    }
    if (std::count(used.begin(), used.end(), true) != 256)
      throw std::runtime_error("incomplete scale coverage");
  }
  void compare(const char *name, int dense, int phase,
               const uint8_t *pixels) const {
    double e = 0, peak = 0;
    for (int j = 0; j < count; ++j) {
      const auto p = pixels + indices[j] * 4;
      if (p[3] != 255)
        throw std::runtime_error("invalid alpha");
      for (int k = 0; k < 3; ++k) {
        double d = std::abs(values[j][k] - p[k]);
        e += d;
        peak = std::max(d, peak);
      }
    }
    if (peak > 14)
      throw std::runtime_error("incorrect output");
    printf("Q,%s,%d,%d,%.7f,%.7f\n", name, dense, phase, e / (3 * count), peak);
  }
};
} // namespace study
