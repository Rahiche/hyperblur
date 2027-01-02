// Single-thread, resident grid microbenchmark. Python writes the checked
// inputs, including a real packed word at every location for each quantized
// treatment.
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>

constexpr int X = 120, Y = 68, N = X * Y, Frames = 16, Methods = 7, Batch = 32;
constexpr const char *names[] = {"exact5", "cell4", "shared", "quarter",
                                 "corner", "walsh", "vertex"};
using Field = std::array<float, N>;
using Word = std::array<uint32_t, N>;
using Lut = std::array<float, 1024>;
struct Context {
  Field g, r[Frames], full[5], cell[4], shared[4], quarter[4], z[5];
  Word packed[3];
  Lut lut[3][5];
  Field out, tmp, buf, shares[5];
};
static Context ctx;

template <typename T> void load(T &a) {
  if (std::fread(&a, sizeof(a), 1, stdin) != 1)
    std::abort();
}

template <int m, int a, int b, int c, int d> void unpack(int id) {
  auto &t = ctx.lut[id];
  auto &s = ctx.packed[id];
  auto &z = ctx.z;
  static_assert(m + a + b + c + d == 32);
  for (int i = 0; i < N; ++i) {
    auto v = s[i];
    z[0][i] = t[0][v >> (32 - m)];
    z[1][i] = t[1][(v >> (b + c + d)) & ((1 << a) - 1)];
    z[2][i] = t[2][(v >> (c + d)) & ((1 << b) - 1)];
    z[3][i] = t[3][(v >> d) & ((1 << c) - 1)];
    z[4][i] = t[4][v & ((1 << d) - 1)];
  }
}

template <int method> void update(int frame) {
  auto &r = ctx.r[frame];
  auto &b = ctx.buf;
  if constexpr (method == 4)
    unpack<8, 6, 6, 6, 6>(0);
  if constexpr (method == 5)
    unpack<8, 8, 6, 6, 4>(1);
  if constexpr (method == 6)
    unpack<8, 9, 6, 6, 3>(2);
  if constexpr (method == 2 || method == 3 || method == 6) {
    auto *s = method == 2 ? ctx.shared : method == 3 ? ctx.quarter : ctx.z + 1;
    // Expand the incident shares and multiply once per mask vertex.
    for (int i = 0; i < N; ++i) {
      bool keep = method == 3 && !(i % 2) && !((i / X) % 2);
      float h = method == 6 ? s[3][i] : keep ? s[3][i] : 0;
      float u = s[0][i], v = s[1][i], w = s[2][i];
      float r4 = r[i] * .25f;
      ctx.shares[1][i] = ((u + v) + (w + h)) * r4;
      ctx.shares[2][i] = ((u - v) + (w - h)) * r4;
      ctx.shares[3][i] = ((u + v) - (w + h)) * r4;
      ctx.shares[4][i] = ((u - v) - (w - h)) * r4;
      b[i] = method == 6 ? ctx.z[0][i] : keep ? 0 : s[3][i];
    }
  }
  for (int y = 0; y < Y; ++y) {
    int yy = (y + 1) % Y;
    for (int x = 0; x < X; ++x) {
      int xx = (x + 1) % X;
      int i = y * X + x, j = y * X + xx, k = yy * X + x, l = yy * X + xx;
      if constexpr (method == 0 || method == 4) {
        auto *s = method == 0 ? ctx.full : ctx.z;
        b[i] = s[0][i] + r[i] * s[1][i] + r[j] * s[2][i] + r[k] * s[3][i] +
               r[l] * s[4][i];
      } else if constexpr (method == 1 || method == 5) {
        auto *s = method == 1 ? ctx.cell : ctx.z;
        float u = r[i] + r[j], v = r[i] - r[j], w = r[k] + r[l],
              z = r[k] - r[l];
        float t = (u + w) * s[1][i] + (v + z) * s[2][i] + (u - w) * s[3][i];
        if constexpr (method == 5)
          t += (v - z) * s[4][i];
        b[i] = s[0][i] + .25f * t;
      } else {
        b[i] += ctx.shares[1][i] + ctx.shares[2][j] + ctx.shares[3][k] +
                ctx.shares[4][l];
      }
    }
  }
}

// Same 23 taps along both axes. Centered values, no intermediate clamping.
void filter() {
  for (int j = 0; j < Y; ++j) {
    float ext[X + 22];
    auto p = &ctx.buf[j * X];
    std::copy_n(p + X - 11, 11, ext);
    std::copy_n(p, X, ext + 11);
    std::copy_n(p, 11, ext + 11 + X);
    for (int i = 0; i < X; ++i) {
      float v = 0;
      for (int k = 0; k < 23; ++k)
        v += ctx.g[k] * ext[i + k];
      ctx.tmp[j * X + i] = v;
    }
  }
  for (int j = 0; j < Y; ++j) {
    float *dest = &ctx.out[j * X];
    std::fill_n(dest, X, 0.f);
    for (int k = 0; k < 23; ++k) {
      auto src = &ctx.tmp[((j + k + Y - 11) % Y) * X];
      for (int i = 0; i < X; ++i)
        dest[i] += ctx.g[k] * src[i];
    }
  }
}

int main(int argc, char **argv) {
  if (argc != 2)
    return 1;
  FILE *check = std::fopen(argv[1], "wb");
  if (!check)
    return 2;
  load(ctx.g);
  load(ctx.r);
  load(ctx.full);
  load(ctx.cell);
  load(ctx.shared);
  load(ctx.quarter);
  load(ctx.packed);
  load(ctx.lut);
  if (std::fgetc(stdin) != EOF)
    return 3;
  std::array<void (*)(int), Methods> fn = {update<0>, update<1>, update<2>,
                                           update<3>, update<4>, update<5>,
                                           update<6>};
  std::array<int, 2 * Methods> order;
  for (int i = 0; i < 2 * Methods; ++i)
    order[i] = i;
  for (auto f : fn) {
    f(0);
    filter();
    std::fwrite(&ctx.buf, sizeof(Field), 1, check);
    std::fwrite(&ctx.out, sizeof(Field), 1, check);
  }
  std::fclose(check);
  std::mt19937 rng(99221);
  std::puts("round,method,stage,us");
  for (int round = -6; round < 61; ++round) {
    std::shuffle(order.begin(), order.end(), rng);
    for (int id : order) {
      int method = id % Methods;
      auto f = fn[method];
      auto start = std::chrono::steady_clock::now();
      for (int t = 0; t < Batch; ++t) {
        f(t % Frames);
        if (id >= Methods)
          filter();
        asm volatile("" ::: "memory");
      }
      auto stop = std::chrono::steady_clock::now();
      double us =
          std::chrono::duration<double, std::micro>(stop - start).count() /
          Batch;
      if (round >= 0)
        std::printf("%d,%s,%s,%.6f\n", round, names[method],
                    id >= Methods ? "filtered" : "projection", us);
    }
  }
}
