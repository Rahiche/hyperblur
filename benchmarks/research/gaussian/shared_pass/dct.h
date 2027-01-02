// DCT-V with Otsuka et al.'s shared window difference and two-FMA recurrence.
// Two independent RGB lines per NEON register, vertical first. An 8x8 tile
// transposes the layout to adjacent rows. Alpha is known to be 255.
namespace rival {
using Vec = float64x2_t;
using U = uint64x2_t;
using Pixel = uint8_t;
constexpr int tile = 8;
struct Brick {
  Vec data[3][tile / 2][tile];
};

template <int K> class Cosine {
  int r;
  double dc, feed[K], beta[K];

public:
  Cosine(int sigma, int radius) : r(radius) {
    const int len = 2 * r + 1;
    dc = 1. / len;
    std::vector<double> g(r + 1);
    double mass = 0;
    for (int x = 0; x <= r; x++) {
      g[x] = std::exp(-.5 * x * x / (sigma * sigma));
      mass += g[x] * (1 + (x > 0));
    }
    for (int i = 0; i < K; i++) {
      double theta = 2 * M_PI * (i + 1) / len, sum = 1;
      for (int x = 1; x <= r; x++)
        sum += 2 * g[x] * std::cos(theta * x);
      beta[i] = 2 * std::cos(theta);
      feed[i] = 2 * sum / (len * mass) * std::cos(theta * r);
    }
  }
  __attribute__((noinline)) void line(Vec *a, int n, Vec *dst) const {
    std::fill(a - 2 * r - 1, a, a[0]);
    std::fill(a + n, a + n + r, a[n - 1]);
    Vec sum = a[0] * double(2 * r + 1);
    Vec prev = {}, p[K] = {}, q[K] = {};
    Vec newest = vdupq_n_f64(dc);
    for (int i = 1 - r; i < n; i++) {
      const Vec diff = a[i + r] - a[i - r - 1];
      const Vec d = diff - prev;
      prev = diff;
      sum += diff;
      Vec v = sum * newest;
#pragma clang loop unroll(full)
      for (int k = 0; k < K; k++) {
        Vec t = vfmaq_n_f64(vfmaq_n_f64(-q[k], d, feed[k]), p[k], beta[k]);
        q[k] = p[k];
        p[k] = t;
        v += t;
      }
      dst[i] = v;
    }
  }
};

template <int K>
void scan(hb::Experiment *pass, const Pixel *src, Pixel *dst, int w, int h,
          int sigma, int r, double forced, double *capture) {
  const int nx = (w + 7) / 8, ny = (h + 7) / 8;
  auto bricks = std::unique_ptr<Brick[]>(new Brick[nx * ny]);
  Cosine<K> op(sigma, r);
  const int pitch = (std::max(nx, ny) * 8 + 3 * r + 32);
  auto mem = std::unique_ptr<Vec[]>(new Vec[24 * pitch]);
  Vec *a[3][4], *b[3][4];
  for (int c = 0; c < 3; c++)
    for (int t = 0; t < 4; t++) {
      a[c][t] = mem.get() + pitch * (4 * c + t) + 2 * r + 8;
      b[c][t] = a[c][t] + pitch * 12;
    }
  for (int X = 0; X < nx; X++) {
    for (int y = 0; y < h; y++) {
      const auto row = src + 4 * (y * w);
      int x = 8 * X;
      if (x + 8 <= w) {
        auto raw = vld4_u8(row + 4 * x);
        for (int c = 0; c < 3; c++) {
          auto v = vreinterpretq_s16_u16(vsubl_u8(raw.val[c], vdup_n_u8(128)));
          auto l = vmovl_s16(vget_low_s16(v)), u = vmovl_high_s16(v);
          a[c][0][y] = vcvtq_f64_s64(vmovl_s32(vget_low_s32(l)));
          a[c][1][y] = vcvtq_f64_s64(vmovl_high_s32(l));
          a[c][2][y] = vcvtq_f64_s64(vmovl_s32(vget_low_s32(u)));
          a[c][3][y] = vcvtq_f64_s64(vmovl_high_s32(u));
        }
      } else {
        for (int c = 0; c < 3; c++)
          for (int i = 0; i < 8; i++)
            a[c][i / 2][y][i % 2] =
                double(row[4 * std::min(w - 1, x + i) + c]) - 128;
      }
    }
    for (int c = 0; c < 3; c++)
      for (int i = 0; i < 4; i++) {
        op.line(a[c][i], h, b[c][i]);
        std::fill(b[c][i] + h, b[c][i] + ny * 8, b[c][i][h - 1]);
      }
    for (int Y = 0; Y < ny; Y++) {
      auto &blk = bricks[X * ny + Y];
      for (int c = 0; c < 3; c++)
        for (int i = 0; i < 4; i++)
          for (int j = 0; j < 4; j++) {
            Vec u = b[c][i][8 * Y + 2 * j], v = b[c][i][8 * Y + 2 * j + 1];
            blk.data[c][j][2 * i] = vzip1q_f64(u, v);
            blk.data[c][j][2 * i + 1] = vzip2q_f64(u, v);
          }
    }
  }
  const double threshold = pass ? .5 - pass->limit(forced) : 1.;
  for (int Y = 0; Y < ny; Y++) {
    for (int X = 0; X < nx; X++) {
      auto &blk = bricks[X * ny + Y];
      for (int c = 0; c < 3; c++)
        for (int j = 0; j < 4; j++)
          std::memcpy(a[c][j] + 8 * X, blk.data[c][j], 8 * sizeof(Vec));
    }
    for (int j = 0; j < 4 && Y * 8 + 2 * j < h; j++) {
      int y = Y * 8 + 2 * j;
      for (int c = 0; c < 3; c++)
        op.line(a[c][j], w, b[c][j]);
      Pixel *row = dst + (4 * w) * y;
      for (int x = 0; x < w; x++) {
        U pack = vdupq_n_u64(0xff000000u);
        Vec dist = {};
        for (int c = 0; c < 3; c++) {
          auto v = b[c][j][x];
          dist = vmaxq_f64(dist, vabdq_f64(vrndnq_f64(v), v));
          auto code = vcvtq_u64_f64(
              vminq_f64(v + vdupq_n_f64(128.5), vdupq_n_f64(255.)));
          pack = vorrq_u64(pack, vshlq_u64(code, vdupq_n_s64(8 * c)));
          if (capture) {
            capture[(y * w + x) * 3 + c] = v[0] + 128;
            if (y + 1 < h)
              capture[((y + 1) * w + x) * 3 + c] = v[1] + 128;
          }
        }
        uint32x2_t pix = vmovn_u64(pack);
        std::memcpy(row + 4 * x, &pix, 4);
        if (y + 1 < h) {
          uint32_t upper = vget_lane_u32(pix, 1);
          std::memcpy(row + 4 * (x + w), &upper, 4);
        }
        if (vmaxvq_f64(dist) >= threshold) {
          for (int k = 0; k < 2 && y + k < h; k++)
            for (int c = 0; c < 3; c++) {
              double z = b[c][j][x][k];
              if (std::abs(z - std::round(z)) >= threshold)
                pass->nominate(row + 4 * w * k, 4 * x + c, y + k, z, forced);
            }
          if (!pass->active())
            return;
        }
      }
    }
  }
}
} // namespace rival
extern "C" int dct(const uint8_t *src, uint8_t *dst, int w, int h, int sigma,
                   int k, int radius, int strategy, double delta, int *stats,
                   double *capture) {
  if (w < 2 || h < 2 || w > 8192 || h > 8192 || radius < 1 ||
      radius > 5 * sigma)
    return 1;
  auto a = strategy
               ? static_cast<hb::Experiment *>(build(w, h, sigma, strategy))
               : nullptr;
  if (strategy && !a)
    return 1;
  if (a)
    a->beginExternal(src);
  switch (k) {
#define CASE(N)                                                                \
  case N:                                                                      \
    rival::scan<N>(a, src, dst, w, h, sigma, radius, delta, capture);          \
    break;
    CASE(6)
    CASE(7) CASE(8) CASE(9) CASE(10)
#undef CASE
        default : release(a);
    return 1;
  }
  if (a)
    a->stats(stats);
  release(a);
  return 0;
}
