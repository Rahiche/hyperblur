#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"
#include "gpu.hpp"

using namespace study;
using Texture = id<MTLTexture>;
using Kernel = id<MTLComputePipelineState>;
enum Method { Lines, Snap, Linear, Mid, Dense, Sparse, Fresh, Count };
const char *names[] = {"lines", "snap",    "linear", "midpoint",
                       "dense", "minimax", "fresh"};
struct Pan {
  int shift, vertical, mode;
};
constexpr int Cycle = 16;
int position(int i) { return std::min(i, 16 - i); }
int main() {
  @autoreleasepool {
    auto dev = MTLCreateSystemDefaultDevice();
    auto q = [dev newCommandQueue];
    NSError *error = nil;
    auto lib = [dev
        newLibraryWithURL:[NSURL fileURLWithPath:@"build/scale/pan.metallib"]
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
    auto update = fn(@"hbPan"), dense = fn(@"reduceEdit"),
         sparse = fn(@"minimax_reduce");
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
    Texture source[9], radius[4];
    for (int i = 0; i < 4; i++) {
      Input sample(i);
      radius[i] = makeTex(dev, W, H, MTLPixelFormatR8Uint, true);
      [radius[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                   mipmapLevel:0
                     withBytes:sample.scale.data()
                   bytesPerRow:W];
    }
    for (auto &s : source)
      s = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
    Input world(0);
    auto buf = world.rgba;
    printf("axis,method,draw,index,us,peak,sum,jump,squares\n");
    for (int vertical = 0; vertical < 2; vertical++) {
      int step = vertical ? 3 : 1;
      fprintf(stderr, "%s %s\n", dev.name.UTF8String,
              vertical ? "vertical" : "horizontal");
      for (int i = 0; i <= 8; i++) {
        for (int y = 0; y < H; y++)
          for (int x = 0; x < W; x++) {
            int u = (x + (!vertical) * i * step) % W,
                v = (y + vertical * i * step) % H;
            memcpy(&buf[4 * (y * W + x)], &world.rgba[4 * (v * W + u)], 4);
          }
        [source[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                     mipmapLevel:0
                       withBytes:buf.data()
                     bytesPerRow:4 * W];
      }
      int cells = (W / 32) * (H / 32) * 32;
      auto lines = [dev newBufferWithLength:8 * cells
                                    options:MTLResourceStorageModePrivate];
      auto boxes = [dev newBufferWithLength:4 * cells
                                    options:MTLResourceStorageModePrivate];
      auto time = [&](int mode, int full, int start, int length) {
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
          for (int frame = start; frame < start + length; frame++) {
            int i = frame % Cycle, x = position(i);
            if (mode == Sparse)
              emit(sparse, source[x], grid);
            else {
              Pan p = {mode >= Dense ? 0 : step * (x - (i >= 8 ? 8 : 0)),
                       mode == Dense ? 0 : vertical, mode == Fresh ? 0 : mode};
              [enc setBytes:&p length:sizeof(p) atIndex:1];
              [enc setBuffer:(mode == Lines || mode == Fresh) ? lines : boxes
                      offset:0
                     atIndex:2];
              emit(mode == Dense ? dense : update, source[x], grid, true);
            }
            emit(h, grid, tmp);
            emit(v, tmp, atlas);
            if (full) {
              [enc setTexture:radius[i % 4] atIndex:2];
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
          return 1e6 * (cb.GPUEndTime - cb.GPUStartTime) / length;
        }
      };
      // Keep just one previous residual per method. Refreshing the
      // integer reference must not overwrite the exact line history.
      auto get = [&](std::vector<uint8_t> &a) {
        [output getBytes:a.data()
             bytesPerRow:W * 4
              fromRegion:MTLRegionMake2D(0, 0, W, H)
             mipmapLevel:0];
      };
      std::vector<std::vector<uint8_t>> reference;
      for (int i = 0; i < Cycle; i++) {
        time(Fresh, 1, i, 1);
        reference.emplace_back(buf.size());
        get(reference.back());
      }
      for (int mode = 0; mode < Fresh; mode++) {
        std::vector<int16_t> prev(buf.size());
        for (int i = 0; i < Cycle; i++) {
          time(mode, 1, i, 1);
          get(buf);
          int peak = 0, jump = 0;
          long long sum = 0, sq = 0;
          for (size_t k = 0; k < buf.size(); k++) {
            int e = int(buf[k]) - reference[i][k];
            peak = std::max(peak, abs(e));
            sum += abs(e);
            if (i) {
              int d = e - prev[k];
              jump = std::max(jump, abs(d));
              sq += d * d;
            }
            prev[k] = e;
          }
          if ((mode == Lines && peak) || (mode <= Mid && peak > 9))
            return 4;
          printf("%d,%s,1,%d,0,%d,%lld,%d,%lld\n", vertical, names[mode], i,
                 peak, sum, jump, sq);
        }
      }
      std::vector<int> order;
      for (int k = 0; k < 2 * Fresh; k++)
        order.push_back(k);
      for (int r = -2; r < 11; r++) {
        std::mt19937 rng(843 + r);
        std::shuffle(order.begin(), order.end(), rng);
        for (int k : order) {
          double us = time(k % Fresh, k / Fresh, 0, 2 * Cycle);
          if (r >= 0)
            printf("%d,%s,%d,%d,%.6f,0,0,0,0\n", vertical, names[k % Fresh],
                   k / Fresh, r, us);
        }
      }
      fflush(stdout);
    }
  }
}
