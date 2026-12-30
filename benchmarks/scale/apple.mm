#define HYPERBLUR_RENDER_LIBRARY
#include "../metal/verify_final.mm"
#include "gpu.hpp"
using namespace study;
int main(int argc, char **argv) {
  @autoreleasepool {
    const std::string mode = argc == 2 ? argv[1] : "";
    bool sparseStudy = mode == "--sparse" || mode == "--window" || mode == "--minimax";
    if (argc > 1 && (!sparseStudy || argc > 2)) return 1;
    int rules = mode == "--minimax" ? 6 : sparseStudy ? 5 : 2;
    int stages = mode == "--sparse" ? 3 : 4;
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
         optimal = function(@"minimax_reduce"),
         shuffled = function(@"shuffled_reduce"),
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
        // Last top-strip pixel uses rows floor((269.5/32)+1.5) and
        // the following row. Retain all eleven vertical neighbors.
        constexpr int drawRows = int((H / 8 - .5) / 32 + 1.5) + 2;
        int rows = task.stage == 4 ? drawRows + 11 : Y;
        auto dispatch = [&](id<MTLComputePipelineState> ps, id<MTLTexture> a,
                            id<MTLTexture> b) {
          [c setComputePipelineState:ps];
          [c setTexture:a atIndex:0];
          [c setTexture:b atIndex:1];
          if (ps == dense) {
            [c dispatchThreadgroups:MTLSizeMake(X, rows, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
          } else {
            auto height = task.stage == 4 ? (ps == v ? drawRows : rows) : b.height;
            [c dispatchThreads:MTLSizeMake(b.width, height, b.depth)
                threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
          }
        };
        BlurParams params{};
        params.width = W;
        params.height = H;
        params.coarseW = X;
        params.coarseH = Y;
        params.kawaseOffset = -2;
        // Study ids 0 spectral, 1 dense, 2 shuffled, 3 shuffled half,
        // 4 shifted bit reversal, 5 minimax. The original suite uses only ids 0 and 1.
        params.sparseMode = task.dense == 3 ? 8 : task.dense == 4 ? 3 : 1;
        auto reducer = task.dense == 5 ? optimal : task.dense == 1 ? dense :
           (task.dense == 2 || task.dense == 3) ? shuffled : spectral;
        for (int j = 0; j < count; ++j) {
          int p = (frame + j) % FRAMES;
          if (task.stage != 0) {
            [c setBytes:&params length:sizeof(params) atIndex:0];
            dispatch(reducer, images[p], grid);
          }
          [c setBytes:&banks[i] length:sizeof(Bank) atIndex:0];
          dispatch(h, grid, mid[i]);
          dispatch(v, mid[i], volume[i]);
          if (task.stage >= 2) {
            [c setTexture:maps[p] atIndex:2];
            if (task.stage >= 3) {
              // Scissor proxy. Same input and width map, 1/8 of the writes.
              [c setComputePipelineState:out];
              [c setTexture:volume[i] atIndex:0];
              [c setTexture:dest atIndex:1];
              [c dispatchThreads:MTLSizeMake(W, H / 8, 1)
                  threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
            } else {
              dispatch(out, volume[i], dest);
            }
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
    const int first = sparseStudy ? 2 : 0; // fit5
    const int last = sparseStudy ? first + 1 : N;
    for (int d = 0; d < rules; ++d)
      for (int p = 0; p < FRAMES; p++) {
        run({first, d, 2}, p, 1);
        [grid getBytes:coarse.data()
            bytesPerRow:X * 8
             fromRegion:MTLRegionMake2D(0, 0, X, Y)
            mipmapLevel:0];
        Field f;
        for (int k = 0; k < X * Y; k++)
          for (int c = 0; c < 3; c++)
            f[k][c] = 255. * float(coarse[4 * k + c]);
        Probe probe(f, p);
        for (int i = first; i < last; ++i) {
          run({i, d, 2}, p, 1);
          [dest getBytes:pixels.data()
              bytesPerRow:W * 4
               fromRegion:MTLRegionMake2D(0, 0, W, H)
              mipmapLevel:0];
          probe.compare(definitions[i].name, d, p, pixels.data());
          if (sparseStudy) for (int stage = 3; stage <= stages; stage++) {
            // Poison the previous render with a different input, including
            // stale rows outside the requested region and the output itself.
            run({i, d, 2}, (p + 1) % FRAMES, 1);
            run({i, d, stage}, p, 1);
            std::vector<uint8_t> strip(W * (H / 8) * 4);
            [dest getBytes:strip.data()
                bytesPerRow:W * 4
                 fromRegion:MTLRegionMake2D(0, 0, W, H / 8)
                mipmapLevel:0];
            if (!std::equal(strip.begin(), strip.end(), pixels.begin()))
              throw std::runtime_error("strip mismatch");
            if (stages == 4) printf("S,fit5,%d,%d,%d,%d\n", d, p, stage, W * (H / 8));
          }
        }
        fflush(stdout);
      }
    for (int r = -2; r < ROUNDS; r++) {
      auto order = schedule(r);
      if (sparseStudy) {
        order.clear();
        for (int d = 0; d < rules; d++)
          for (int s = 1; s <= stages; s++)
            order.push_back({first, d, s});
        std::mt19937 rng(1717 + r);
        std::shuffle(order.begin(), order.end(), rng);
      }
      for (auto task : order) {
        double ms = run(task, (r + FRAMES) % FRAMES, BATCH);
        if (r >= 0)
          printf("T,%s,%d,%d,%d,%.9f\n", definitions[task.index].name,
                 task.dense, task.stage, r, ms);
      }
      fflush(stdout);
    }
  }
}
