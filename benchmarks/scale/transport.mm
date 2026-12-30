#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"
#include "gpu.hpp"

using namespace study;
using Texture = id<MTLTexture>;
using Kernel = id<MTLComputePipelineState>;
struct Pos {
  int x, y;
};
struct Motion {
  Pos shift, cell;
  unsigned limit, reset;
};
struct Cell {
  unsigned total[4], error, pad[3];
};
struct Damage {
  unsigned count, index;
};
static_assert(sizeof(Motion) == 24 && sizeof(Cell) == 32 &&
              sizeof(Damage) == 8);
enum Method { Exact, Dense, Sparse, Pair, Split, Cap, Count };
const char *names[Count] = {"exact", "dense", "minimax",
                            "pair",  "split", "cap"};
struct Trial {
  int dx, dy, edits;
};
const Trial trials[] = {{1, 1, 0},  {4, 3, 0},   {12, 9, 0}, {29, 30, 0},
                        {4, 3, 1},  {0, 4, 1},   {1, 1, 2},  {4, 3, 2},
                        {12, 9, 2}, {29, 30, 2}, {1, 1, 3}};
constexpr int lit[] = {0, 3, 5, 8};
constexpr int cardX = 1741, cardY = 902, cardW = 288, cardH = 160;
bool intersects(int x, int y, int d, int e) {
  return x < cardX + d + cardW && x + 32 > cardX + d && y < cardY + e + cardH &&
         y + 32 > cardY + e;
}
int roundCell(int a) { return a > 16 ? 1 : a < -16 ? -1 : 0; }

int main() {
  @autoreleasepool {
    auto dev = MTLCreateSystemDefaultDevice();
    auto q = [dev newCommandQueue];
    NSError *error = nil;
    auto lib = [dev
        newLibraryWithURL:[NSURL
                              fileURLWithPath:@"build/scale/transport.metallib"]
                    error:&error];
    if (!lib) {
      NSLog(@"%@", error);
      return 1;
    }
    auto fn = [&](NSString *name) {
      NSError *e = nil;
      auto ps = [dev
          newComputePipelineStateWithFunction:[lib newFunctionWithName:name]
                                        error:&e];
      if (!ps || ps.threadExecutionWidth != 32) {
        NSLog(@"%@ %@", name, e);
        exit(2);
      }
      return ps;
    };
    auto pair = fn(@"hbPair"), split = fn(@"hbSplit"), join = fn(@"hbJoin"),
         dense = fn(@"reduceEdit"), sparse = fn(@"minimax_reduce");
    auto h = fn(@"horizontal"), v = fn(@"vertical"), draw = fn(@"variable");
    auto grid = makeTex(dev, X, Y, MTLPixelFormatRGBA16Float);
    auto output = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
    auto volume = [&]() {
      auto d = [[MTLTextureDescriptor alloc] init];
      d.textureType = MTLTextureType3D;
      d.width = X;
      d.height = Y;
      d.depth = 5;
      d.pixelFormat = MTLPixelFormatRGBA16Float;
      d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
      d.storageMode = MTLStorageModePrivate;
      return [dev newTextureWithDescriptor:d];
    };
    auto tmp = volume(), atlas = volume();
    Bank bank(definitions[2]);
    auto parts = [dev newBufferWithLength:64 * X * Y
                                  options:MTLResourceStorageModePrivate];
    id<MTLBuffer> state[2], damage[4];
    Texture image[4], radii[4];
    for (int i = 0; i < 2; i++)
      state[i] = [dev newBufferWithLength:sizeof(Cell) * X * Y
                                  options:MTLResourceStorageModeShared];
    for (int i = 0; i < 4; i++) {
      Input sample(i);
      image[i] = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
      radii[i] = makeTex(dev, W, H, MTLPixelFormatR8Uint, true);
      [radii[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                  mipmapLevel:0
                    withBytes:sample.scale.data()
                  bytesPerRow:W];
      damage[i] = [dev newBufferWithLength:X * Y * sizeof(Damage)
                                   options:MTLResourceStorageModeShared];
    }
    Input scene(0);
    std::vector<uint8_t> source(W * H * 4);
    printf("type,dx,dy,edits,method,draw,index,us,peak,sum,blockDelta,budget,"
           "carried\n");
    for (const auto t : trials) {
      const int dx = t.dx, dy = t.dy;
      fprintf(stderr, "%s %d %d edits %d\n", dev.name.UTF8String, dx, dy,
              t.edits);
      const Pos pos[] = {{0, 0}, {dx, dy}, {0, 2 * dy}, {-dx, dy}};
      Motion params[4];
      std::vector<Cell> truth[4];
      for (int i = 0; i < 4; i++) {
        auto a = pos[i], prev = pos[(i + 3) % 4];
        int sx = a.x - prev.x, sy = a.y - prev.y;
        params[i] = {{sx, sy}, {roundCell(sx), roundCell(sy)}, 0, 0};
        auto edits = static_cast<Damage *>(damage[i].contents);
        for (int y = 0; y < Y; y++)
          for (int x = 0; x < X; x++) {
            auto &e = edits[y * X + x];
            int u = 32 * (x - 2), w = 32 * (y - 2);
            e = {0, 0};
            if (t.edits == 3)
              e = {unsigned(abs(lit[i] - lit[(i + 3) % 4])), 0};
            if (t.edits == 2)
              e = {1,
                   unsigned(((13 - prev.x) & 31) + 32 * ((17 - prev.y) & 31))};
            if ((t.edits == 1 || t.edits == 2) &&
                (intersects(u, w, sx, sy) || intersects(u, w, 0, 0)))
              e = {1024, 0};
          }
        for (int y = 0; y < H; y++)
          for (int x = 0; x < W; x++) {
            int u = x + a.x, w = y + a.y;
            auto dest = &source[4 * (y * W + x)];
            memcpy(dest, &scene.rgba[4 * (((w + H) % H) * W + (u + W) % W)], 4);
            if (t.edits == 3 && (u & 31) == 13 && (w & 31) >= 8 &&
                (w & 31) < 16)
              memset(dest, (w & 31) < 8 + lit[i] ? 255 : 0, 3);
            if (t.edits == 2 && (u & 31) == 13 && (w & 31) == 17)
              memset(dest, (i & 1) ? 255 : 0, 3);
            if ((t.edits == 1 || t.edits == 2) && x >= cardX &&
                x < cardX + cardW && y >= cardY && y < cardY + cardH) {
              dest[0] = i * 80;
              dest[1] = 255 - i * 80;
              dest[2] = ((x + y + i * 13) & 32) ? 255 : 0;
            }
          }
        [image[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                    mipmapLevel:0
                      withBytes:source.data()
                    bytesPerRow:W * 4];
        truth[i].resize(X * Y);
        for (int y = 0; y < Y; y++)
          for (int x = 0; x < X; x++) {
            auto &cell = truth[i][y * X + x];
            for (int b = 0; b < 32; b++)
              for (int a0 = 0; a0 < 32; a0++) {
                int u = std::clamp((x - 2) * 32 + a0, 0, W - 1),
                    w = std::clamp((y - 2) * 32 + b, 0, H - 1);
                for (int c = 0; c < 4; c++)
                  cell.total[c] += source[(w * W + u) * 4 + c];
              }
          }
      }
      auto run = [&](int mode, int full, int start, int count) {
        @autoreleasepool {
          auto cb = [q commandBuffer];
          auto enc = [cb computeCommandEncoder];
          auto emit = [&](Kernel ps, Texture a, Texture b, bool lanes = false) {
            [enc setComputePipelineState:ps];
            [enc setTexture:a atIndex:0];
            [enc setTexture:b atIndex:1];
            if (lanes)
              [enc dispatchThreadgroups:MTLSizeMake(X, Y, 1)
                  threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            else
              [enc dispatchThreads:MTLSizeMake(b.width, b.height, b.depth)
                  threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
          };
          [enc setBytes:&bank length:sizeof(bank) atIndex:0];
          for (int j = 0; j < count; j++) {
            int i = (start + j) % 4;
            Motion m = params[i];
            m.limit = mode == Cap ? 8 : 0;
            m.reset = mode == Exact;
            if (mode == Sparse)
              emit(sparse, image[i], grid);
            else if (mode == Dense) {
              Pos origin = {};
              [enc setBytes:&origin length:sizeof(origin) atIndex:1];
              emit(dense, image[i], grid, true);
            } else {
              [enc setBytes:&m length:sizeof(m) atIndex:1];
              [enc setBuffer:state[i % 2] offset:0 atIndex:2];
              [enc setBuffer:parts offset:0 atIndex:3];
              [enc setBuffer:state[(i + 1) % 2] offset:0 atIndex:4];
              [enc setBuffer:damage[i] offset:0 atIndex:5];
              if (mode == Exact || mode == Pair) {
                [enc setTexture:mode == Exact ? image[i] : image[(i + 3) % 4]
                        atIndex:2];
                emit(pair, image[i], grid, true);
              } else {
                emit(split, image[i], grid, true);
                emit(join, image[i], grid);
              }
            }
            emit(h, grid, tmp);
            emit(v, tmp, atlas);
            if (full) {
              [enc setTexture:radii[i] atIndex:2];
              emit(draw, atlas, output);
            }
          }
          [enc endEncoding];
          [cb commit];
          [cb waitUntilCompleted];
          if (cb.status != MTLCommandBufferStatusCompleted) {
            NSLog(@"%@", cb.error);
            exit(3);
          }
          return 1e6 * (cb.GPUEndTime - cb.GPUStartTime) / count;
        }
      };
      std::vector<uint8_t> ref[4], buf(W * H * 4);
      auto get = [&](std::vector<uint8_t> &b) {
        b.resize(W * H * 4);
        [output getBytes:b.data()
             bytesPerRow:4 * W
              fromRegion:MTLRegionMake2D(0, 0, W, H)
             mipmapLevel:0];
      };
      for (int i = 0; i < 4; i++) {
        run(Exact, 1, i, 1);
        get(ref[i]);
      }
      for (int mode = 0; mode < Count; mode++) {
        run(Exact, 0, 3, 1);
        for (int n = 0; n < (mode == Cap ? 20 : 4); n++) {
          int i = n % 4;
          run(mode, 1, i, 1);
          get(buf);
          int peak = 0, delta = 0, budget = 0, carried = 0;
          long long sum = 0;
          for (size_t j = 0; j < buf.size(); j++) {
            int e = abs(int(buf[j]) - ref[i][j]);
            peak = std::max(peak, e);
            sum += e;
          }
          if (mode != Dense && mode != Sparse) {
            auto s = static_cast<Cell *>(state[1 - i % 2].contents);
            for (int k = 0; k < X * Y; k++) {
              int limit = int(s[k].error);
              budget = std::max(budget, limit);
              if (limit)
                carried++;
              for (int c = 0; c < 4; c++) {
                int e = abs(int(s[k].total[c]) - int(truth[i][k].total[c]));
                delta = std::max(delta, e);
                if (e > limit * 255 || limit > (mode == Cap ? 8 : 0)) {
                  fprintf(stderr,
                          "invalid %s step %d tile %d,%d channel %d error %d "
                          "limit %d\n",
                          names[mode], n, k % X, k / X, c, e, limit);
                  exit(4);
                }
              }
            }
            if ((mode != Cap && peak > 0) || peak > 3)
              return 5;
          }
          printf("check,%d,%d,%d,%s,1,%d,0,%d,%lld,%d,%d,%d\n", dx, dy, t.edits,
                 names[mode], n, peak, sum, delta, budget, carried);
        }
      }
      // Cumulative black-to-white changes are a bound check, not a timing
      // trial.
      if (t.edits == 3)
        continue;
      std::vector<int> order;
      for (int j = 0; j < 2 * Count; j++)
        order.push_back(j);
      for (int r = -2; r < 11; r++) {
        std::mt19937 seed(431 + r);
        std::shuffle(order.begin(), order.end(), seed);
        for (int item : order) {
          int mode = item % Count, full = item / Count;
          run(Exact, 0, 3, 1);
          double us = run(mode, full, 0, 36);
          if (r >= 0)
            printf("timing,%d,%d,%d,%s,%d,%d,%.6f,0,0,0,0,0\n", dx, dy, t.edits,
                   names[mode], full, r, us);
        }
      }
      fflush(stdout);
    }
  }
}
