#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"
#include "gpu.hpp"
using namespace study;
int main(int argc, char **argv) {
  @autoreleasepool {
    auto dev = MTLCreateSystemDefaultDevice();
    auto q = [dev newCommandQueue];
    NSError *error = nil;
    auto lib = [dev
        newLibraryWithURL:[NSURL fileURLWithPath:@"build/scale/atlas.metallib"]
                    error:&error];
    if (!lib) {
      NSLog(@"%@", error);
      return 2;
    }
    auto function = [&](NSString *name) {
      NSError *e = nil;
      auto p = [dev
          newComputePipelineStateWithFunction:[lib newFunctionWithName:name]
                                        error:&e];
      if (!p) {
        NSLog(@"%@ %@", name, e);
        exit(3);
      }
      return p;
    };
    auto spectral = function(@"study_reduce"),
         dense = function(@"hyperblur_direct_down_32x_simd");
    auto h = function(@"horizontal"), v = function(@"vertical"),
         out = function(@"variable");
    id<MTLTexture> images[FRAMES], maps[FRAMES], mid[N], volume[N];
    auto grid = makeTex(dev, X, Y, MTLPixelFormatRGBA16Float, true);
    auto dest = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
    std::vector<Bank> banks;
    for (int i = 0; i < FRAMES; i++) {
      Input input(i);
      images[i] = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
      maps[i] = makeTex(dev, W, H, MTLPixelFormatR8Uint, true);
      [images[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                   mipmapLevel:0
                     withBytes:input.rgba.data()
                   bytesPerRow:W * 4];
      [maps[i] replaceRegion:MTLRegionMake2D(0, 0, W, H)
                 mipmapLevel:0
                   withBytes:input.scale.data()
                 bytesPerRow:W];
    }
    for (int i = 0; i < N; i++) {
      const auto &def = definitions[i];
      banks.emplace_back(def);
      auto t = [[MTLTextureDescriptor alloc] init];
      t.textureType = MTLTextureType3D;
      t.width = X;
      t.height = Y;
      t.depth = def.n;
      t.pixelFormat = MTLPixelFormatRGBA16Float;
      t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
      t.storageMode = MTLStorageModePrivate;
      mid[i] = [dev newTextureWithDescriptor:t];
      volume[i] = [dev newTextureWithDescriptor:t];
    }
    auto run = [&](study::Task task, int frame, int count) {
      @autoreleasepool {
        auto cb = [q commandBuffer];
        auto c = [cb computeCommandEncoder];
        int i = task.index;
        auto dispatch = [&](id<MTLComputePipelineState> ps, id<MTLTexture> a,
                            id<MTLTexture> b) {
          [c setComputePipelineState:ps];
          [c setTexture:a atIndex:0];
          [c setTexture:b atIndex:1];
          if (ps == dense) {
            [c dispatchThreadgroups:MTLSizeMake(X, Y, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
          } else {
            [c dispatchThreads:MTLSizeMake(b.width, b.height, b.depth)
                threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
          }
        };
        BlurParams params{};
        params.width = W;
        params.height = H;
        params.coarseW = X;
        params.coarseH = Y;
        params.kawaseOffset = -2;
        params.sparseMode = 1;
        for (int j = 0; j < count; ++j) {
          int p = (frame + j) % FRAMES;
          if (task.stage != 0) {
            [c setBytes:&params length:sizeof(params) atIndex:0];
            dispatch(task.dense ? dense : spectral, images[p], grid);
          }
          [c setBytes:&banks[i] length:sizeof(Bank) atIndex:0];
          dispatch(h, grid, mid[i]);
          dispatch(v, mid[i], volume[i]);
          if (task.stage == 2) {
            [c setTexture:maps[p] atIndex:2];
            dispatch(out, volume[i], dest);
          }
        }
        [c endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) {
          NSLog(@"%@", cb.error);
          exit(4);
        }
        return (cb.GPUEndTime - cb.GPUStartTime) * 1000 / count;
      }
    };
    fprintf(stderr, "GPU %s\n", dev.name.UTF8String);
    std::vector<__fp16> coarse(X * Y * 4);
    std::vector<uint8_t> pixels(W * H * 4);
    for (int d = 0; d < 2; ++d)
      for (int p = 0; p < FRAMES; p++) {
        run({0, d, 2}, p, 1);
        [grid getBytes:coarse.data()
            bytesPerRow:X * 8
             fromRegion:MTLRegionMake2D(0, 0, X, Y)
            mipmapLevel:0];
        Field f;
        for (int k = 0; k < X * Y; k++)
          for (int c = 0; c < 3; c++)
            f[k][c] = 255. * float(coarse[4 * k + c]);
        Probe probe(f, p);
        for (int i = 0; i < N; ++i) {
          run({i, d, 2}, p, 1);
          [dest getBytes:pixels.data()
              bytesPerRow:W * 4
               fromRegion:MTLRegionMake2D(0, 0, W, H)
              mipmapLevel:0];
          probe.compare(definitions[i].name, d, p, pixels.data());
        }
        fflush(stdout);
      }
    for (int r = -2; r < ROUNDS; r++) {
      for (auto task : schedule(r)) {
        double ms = run(task, (r + FRAMES) % FRAMES, BATCH);
        if (r >= 0)
          printf("T,%s,%d,%d,%d,%.9f\n", definitions[task.index].name,
                 task.dense, task.stage, r, ms);
      }
      fflush(stdout);
    }
  }
}
