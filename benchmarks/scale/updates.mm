#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"
#include "gpu.hpp"

using namespace study;
using Texture = id<MTLTexture>;
using Kernel = id<MTLComputePipelineState>;
constexpr int CX = 61, CY = 34, L = 5;
constexpr int pan[] = {0, 1, 2, 1};
enum Mode {
  Fresh,
  Tile,
  Halo,
  Bounded,
  Rank,
  RankBound,
  Scroll,
  ScrollReuse,
  Exact,
  Slide,
  SparsePan,
  SharedStrip
};
const char *methods[] = {"fresh", "tile",      "halo",    "bounded",
                         "rank",  "rankBound", "scroll",  "scrollReuse",
                         "exact", "slide",     "minimax", "strip"};
enum Output { Prepare, FixedDepth, Moving };
const char *outputs[] = {"prepare", "fixed", "moving"};
int main(int argc, char **argv) {
  const bool vertical = argc == 3 && std::string(argv[2]) == "vertical";
  const int step = argc >= 2 ? std::atoi(argv[1]) : 32;
  if (argc > (vertical ? 3 : 2) || step < 1 || step > (vertical ? 31 : 32) ||
      W % 32)
    return 1;
  @autoreleasepool {
    auto dev = MTLCreateSystemDefaultDevice();
    auto q = [dev newCommandQueue];
    fprintf(stderr, "GPU %s\n", dev.name.UTF8String);
    NSError *error = nil;
    auto lib = [dev
        newLibraryWithURL:
            [NSURL fileURLWithPath:(vertical ? @"build/scale/vertical.metallib"
                                             : @"build/scale/updates.metallib")]
                    error:&error];
    if (!lib) {
      NSLog(@"%@", error);
      return 2;
    }
    auto function = [&](NSString *name) {
      NSError *e = nil;
      auto ps = [dev
          newComputePipelineStateWithFunction:[lib newFunctionWithName:name]
                                        error:&e];
      if (!ps || ps.threadExecutionWidth != 32) {
        NSLog(@"%@ %@", name, e);
        exit(3);
      }
      return ps;
    };
    auto sparse = function(@"minimax_reduce");
    auto slide = function(@"slideEdit");
    auto gather = function(@"gatherEdit"), apply = function(@"applyEdit");
    auto strips = [dev newBufferWithLength:(X * Y + std::max(X, Y)) * 16
                                   options:MTLResourceStorageModePrivate];
    auto counts = [dev newBufferWithLength:X * Y * 16
                                   options:MTLResourceStorageModeShared];
    auto nextCounts = [dev newBufferWithLength:X * Y * 16
                                       options:MTLResourceStorageModeShared];
    auto reduce = function(@"reduceEdit"), roll = function(@"rollGrid"),
         rank = function(@"rankEdit");
    auto h = function(@"localH"), v = function(@"localV"),
         draw = function(@"localDraw");
    auto makeGrid = [&]() {
      return makeTex(dev, X, Y, MTLPixelFormatRGBA16Float);
    };
    auto makeVolume = [&]() {
      auto d = [[MTLTextureDescriptor alloc] init];
      d.textureType = MTLTextureType3D;
      d.width = X;
      d.height = Y;
      d.depth = L;
      d.pixelFormat = MTLPixelFormatRGBA16Float;
      d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
      d.storageMode = MTLStorageModePrivate;
      return [dev newTextureWithDescriptor:d];
    };
    Texture grid[2] = {makeGrid(), makeGrid()}, base = makeGrid();
    auto mid = makeVolume(), volume = makeVolume(), anchor = makeVolume();
    auto dest = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
    Texture images[2][FRAMES], maps[FRAMES];
    Input scene(0);
    for (int i = 0; i < FRAMES; i++) {
      Input changing(i);
      maps[i] = makeTex(dev, W, H, MTLPixelFormatR8Uint, true);
      [maps[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                 mipmapLevel:0
                   withBytes:changing.scale.data()
                 bytesPerRow:W];
      for (int kind = 0; kind < 2; kind++) {
        auto pixels = scene.rgba;
        if (kind == 1) {
          for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
              memcpy(&pixels[(y * W + x) * 4],
                     &scene.rgba[(vertical ? ((y + step * pan[i]) % H) * W + x
                                           : y * W + (x + step * pan[i]) % W) *
                                 4],
                     4);
        } else {
          for (int y = (CY - 2) * 32; y < (CY - 1) * 32; y++)
            for (int x = (CX - 2) * 32; x < (CX - 1) * 32; x++) {
              auto p = &pixels[(y * W + x) * 4];
              p[0] = i == 3 ? 0 : 255;
              p[1] = i * 85;
              p[2] = i % 2 ? 255 : 0;
            }
        }
        images[kind][i] = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
        [images[kind][i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                           mipmapLevel:0
                             withBytes:pixels.data()
                           bytesPerRow:W * 4];
      }
    }
    const auto &def = definitions[2];
    Bank bank(def);
    float taps[L][12];
    int cutoff = 0;
    for (int k = 0; k < L; k++)
      for (int j = 0; j <= 11; j++) {
        taps[k][j] = float(def.table[k][j + 1]) / float(1 << 24);
        if (255. * taps[k][0] * taps[k][j] > 1)
          cutoff = std::max(cutoff, j);
      }
    fprintf(stderr, "one-code radius %d\n", cutoff);
    // All frames use 4K source textures. The untimed initialization supplies
    // a valid previous result, including the pixels outside fixed redraws.
    auto run = [&](int mode, int output, int start, int count,
                   bool seed = false) {
      @autoreleasepool {
        auto cb = [q commandBuffer];
        auto c = [cb computeCommandEncoder];
        auto dispatch = [&](Kernel ps, Texture input, Texture out, int x, int y,
                            int w, int height, int z = 1) {
          int origin[2] = {x, y};
          [c setComputePipelineState:ps];
          [c setTexture:input atIndex:0];
          [c setTexture:out atIndex:1];
          [c setBytes:origin length:sizeof(origin) atIndex:1];
          if (ps == reduce || ps == slide || ps == gather) {
            [c dispatchThreadgroups:MTLSizeMake(w, height, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
          } else if (ps == rank) {
            [c dispatchThreadgroups:MTLSizeMake((w + 31) / 32, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
          } else {
            [c dispatchThreads:MTLSizeMake(w, height, z)
                threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
          }
        };
        const bool scroll = mode >= Scroll;
        const int r = (mode == Bounded || mode == RankBound) ? cutoff : 11;
        const int d = 2 * r + 1;
        [c setBytes:&bank length:sizeof(bank) atIndex:0];
        for (int j = 0; j < count; j++) {
          int i = (start + j) % FRAMES;
          auto src = images[scroll][i];
          auto dst = seed ? anchor : volume;
          if (mode == Rank || mode == RankBound) {
            [c setBytes:taps length:sizeof(taps) atIndex:0];
            [c setTexture:base atIndex:2];
            [c setTexture:anchor atIndex:3];
            [c setBytes:&r length:sizeof(r) atIndex:2];
            dispatch(rank, src, dst, CX, CY, d * d * L, 1);
            [c setBytes:&bank length:sizeof(bank) atIndex:0];
          } else {
            auto g = seed ? base : grid[0];
            if (mode == SharedStrip) {
              int amount = step * (pan[i] - pan[(i + 3) % 4]);
              int cell = amount > 16 ? 1 : amount < -16 ? -1 : 0;
              int residual = amount - cell * 32;
              [c setBuffer:(i % 2 ? nextCounts : counts) offset:0 atIndex:2];
              [c setBuffer:strips offset:0 atIndex:3];
              [c setBuffer:(i % 2 ? counts : nextCounts) offset:0 atIndex:4];
              dispatch(gather, src, g, residual, cell, X, Y);
              dispatch(apply, src, g, residual, cell, X, Y);
            } else if (mode == SparsePan) {
              dispatch(sparse, src, g, 0, 0, X, Y);
            } else if (mode == Exact || mode == Slide) {
              int amount =
                  mode == Exact ? 0 : step * (pan[i] - pan[(i + 3) % 4]);
              [c setTexture:images[1][(i + 3) % 4] atIndex:2];
              const int cell = amount > 16 ? 1 : amount < -16 ? -1 : 0;
              [c setBuffer:(mode == Exact || i % 2 ? nextCounts : counts)
                    offset:0
                   atIndex:2];
              [c setBuffer:(mode == Exact || i % 2 ? counts : nextCounts)
                    offset:0
                   atIndex:4];
              dispatch(slide, src, g, amount - cell * 32, cell, X, Y);
            } else if (mode == ScrollReuse) {
              int shift = pan[i] - pan[(i + 3) % 4];
              g = grid[(i + 1) % 2];
              dispatch(roll, grid[i % 2], g, shift, 0, X, Y);
              int left = 2 + std::max(0, -shift),
                  right = 2 + std::max(0, shift);
              dispatch(reduce, src, g, 0, 0, left, Y);
              dispatch(reduce, src, g, X - right, 0, right, Y);
            } else if (mode == Fresh || mode == Scroll) {
              dispatch(reduce, src, g, 0, 0, X, Y);
            } else {
              dispatch(reduce, src, g, CX, CY, 1, 1);
            }
            if (mode == Halo || mode == Bounded) {
              dispatch(h, g, mid, CX - r, CY, d, 1, L);
              dispatch(v, mid, dst, CX - r, CY - r, d, d, L);
            } else {
              dispatch(h, g, mid, 0, 0, X, Y, L);
              dispatch(v, mid, dst, 0, 0, X, Y, L);
            }
          }
          if (output != Prepare) {
            [c setTexture:maps[output == Moving ? i : 0] atIndex:2];
            // Both adjacent cells may contribute through bilinear sampling.
            if (output == FixedDepth && mode != Fresh && !scroll)
              dispatch(draw, dst, dest, (CX - r - 3) * 32, (CY - r - 3) * 32,
                       (d + 2) * 32, (d + 2) * 32);
            else
              dispatch(draw, dst, dest, 0, 0, W, H);
          }
        }
        [c endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) {
          NSLog(@"%@", cb.error);
          exit(4);
        }
        return (cb.GPUEndTime - cb.GPUStartTime) * 1e6 / count;
      }
    };
    auto initialize = [&](int mode, int output) {
      int ref = mode >= Exact ? Exact : mode >= Scroll ? Scroll : Fresh;
      if (mode == Rank || mode == RankBound)
        run(ref, Prepare, 3, 1, true);
      run(ref, output, 3, 1);
    };
    auto pixels = [&]() {
      std::vector<uint8_t> data(W * H * 4);
      [dest getBytes:data.data()
          bytesPerRow:W * 4
           fromRegion:MTLRegionMake2D(0, 0, W, H)
          mipmapLevel:0];
      return data;
    };
    printf("type,method,output,index,us,radius,peak,absolute,changed\n");
    std::vector<std::pair<int, int>> tasks;
    for (int mode = step == 32 ? Fresh : Scroll;
         mode <= (step == 32 ? ScrollReuse : SharedStrip); mode++) {
      if (step != 32 && mode == ScrollReuse)
        continue;
      for (int output = Prepare; output <= Moving; output++) {
        if (mode >= Scroll && output == FixedDepth)
          continue;
        if (output == Moving && (mode == Bounded || mode == RankBound))
          continue;
        tasks.push_back({mode, output});
        if (output == Prepare)
          continue;
        std::vector<std::vector<uint8_t>> reference;
        for (int i = 0; i < FRAMES; i++) {
          run(step < 32        ? Exact
              : mode >= Scroll ? Scroll
                               : Fresh,
              output, i, 1);
          reference.push_back(pixels());
        }
        initialize(mode, output);
        if (mode == Slide || mode == SharedStrip)
          run(mode, Prepare, 0, 128);
        for (int i = 0; i < FRAMES; i++) {
          run(mode, output, i, 1);
          if (mode == Slide || mode == SharedStrip) {
            const auto *t = (uint32_t *)(i % 2 == 0 ? nextCounts.contents
                                                    : counts.contents);
            Input check(0);
            for (int ty = 0; ty < Y; ty++)
              for (int tx = 0; tx < X; tx++) {
                unsigned raw[4] = {};
                for (int y = 0; y < 32; y++)
                  for (int x = 0; x < 32; x++) {
                    int sy = std::clamp((ty - 2) * 32 + y, 0, H - 1);
                    int sx = std::clamp((tx - 2) * 32 + x, 0, W - 1);
                    if (vertical)
                      sy = (sy + step * pan[i]) % H;
                    else
                      sx = (sx + step * pan[i]) % W;
                    for (int k = 0; k < 4; k++)
                      raw[k] += check.rgba[(sy * W + sx) * 4 + k];
                  }
                for (int k = 0; k < 4; k++)
                  if (t[(vertical ? tx * Y + ty : ty * X + tx) * 4 + k] !=
                      raw[k]) {
                    fprintf(stderr, "wrong exact sum at %d,%d,%d,%d\n", tx, ty,
                            k, i);
                    return 6;
                  }
              }
          }
          auto data = pixels();
          int peak = 0, changed = 0;
          long long sum = 0;
          for (size_t k = 0; k < data.size(); k++) {
            int diff = abs(int(data[k]) - reference[i][k]);
            peak = std::max(peak, diff);
            sum += diff;
            changed += diff != 0;
          }
          printf("check,%s,%s,%d,0,%d,%d,%lld,%d\n", methods[mode],
                 outputs[output], i, cutoff, peak, sum, changed);
          int limit = (step < 32 && mode == Scroll)            ? 2
                      : mode == SparsePan                      ? 255
                      : (mode == Bounded || mode == RankBound) ? 2
                      : mode == Rank                           ? 1
                                                               : 0;
          if (peak > limit) {
            fprintf(stderr, "failed %s %s frame %d peak %d\n", methods[mode],
                    outputs[output], i, peak);
            return 5;
          }
        }
      }
    }
    for (int round = -2; round < ROUNDS; round++) {
      std::mt19937 gen(8741 + round);
      std::shuffle(tasks.begin(), tasks.end(), gen);
      for (auto [mode, output] : tasks) {
        initialize(mode, output);
        double us = run(mode, output, 0, BATCH);
        if (round >= 0)
          printf("timing,%s,%s,%d,%.6f,%d,0,0,0\n", methods[mode],
                 outputs[output], round, us, cutoff);
      }
    }
  }
}
