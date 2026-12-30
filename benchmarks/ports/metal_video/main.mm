#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <TargetConditionals.h>
#if TARGET_OS_IOS
#import <UIKit/UIKit.h>
#endif
#include "../../scale/gpu.hpp"
#include <cstdio>

using Tex = id<MTLTexture>;
using PS = id<MTLComputePipelineState>;
constexpr int W = 1920, H = 1080, X = (W + 31) / 32 + 4, Y = (H + 31) / 32 + 4;
static void require(bool ok, NSString *reason) {
  if (!ok)
    @throw [NSException exceptionWithName:@"VideoBenchmark"
                                   reason:reason
                                 userInfo:nil];
}

static NSDictionary *measure(NSString *dir) {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice();
  require(d != nil, @"Metal unavailable");
  auto queue = [d newCommandQueue];
  NSError *error = nil;
  auto code = [NSString stringWithContentsOfFile:
                            [dir stringByAppendingPathComponent:@"video.metal"]
                                        encoding:NSUTF8StringEncoding
                                           error:&error];
  require(code != nil, error.description);
  auto lib = [d newLibraryWithSource:code options:nil error:&error];
  require(lib != nil, error.description);
  auto pipeline = [&](NSString *name) {
    NSError *e = nil;
    auto p =
        [d newComputePipelineStateWithFunction:[lib newFunctionWithName:name]
                                         error:&e];
    require(p != nil, e.description);
    return p;
  };
  // Only the optional --cells build links the render pipelines.
  bool cells = [lib.functionNames containsObject:@"glassCell"];
  auto render = [&](NSString *vertex, NSString *fragment) {
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = [lib newFunctionWithName:vertex];
    desc.fragmentFunction = [lib newFunctionWithName:fragment];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    NSError *e = nil;
    auto state = [d newRenderPipelineStateWithDescriptor:desc error:&e];
    require(state != nil, e.description);
    return state;
  };
  auto pixel = cells ? render(@"wholeScreen", @"glassPixel") : nil;
  auto instance = cells ? render(@"glassCell", @"glassInstance") : nil;
  auto planeDraw = cells ? pipeline(@"planeDraw") : nil;
  auto boundedDraw = cells ? pipeline(@"boundedDraw") : nil;
  auto compact = pipeline(@"compact");
  auto convert = pipeline(@"convertFrame"), means = pipeline(@"means"),
       horizontal = pipeline(@"horizontal"), vertical = pipeline(@"vertical"),
       compose = pipeline(@"compose");
  require(means.threadExecutionWidth == 32, @"Expected 32-lane SIMD");
  auto texture = [&](int w, int h, int depth, MTLPixelFormat format, bool target = false) {
    auto t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                width:w
                                                               height:h
                                                            mipmapped:NO];
    if (depth > 1) {
      t.textureType = MTLTextureType3D;
      t.depth = depth;
    }
    t.storageMode = MTLStorageModeShared;
    t.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    if (target)
      t.usage |= MTLTextureUsageRenderTarget;
    auto tex = [d newTextureWithDescriptor:t];
    require(tex != nil, @"Texture allocation");
    return tex;
  };
  auto grid = texture(X, Y, 1, MTLPixelFormatRGBA16Float);
  auto tmp = texture(X, Y, 5, MTLPixelFormatRGBA16Float),
       atlas = texture(X, Y, 5, MTLPixelFormatRGBA16Float);
  auto copy = texture(W, H, 1, MTLPixelFormatRGBA8Unorm),
       out = texture(W, H, 1, MTLPixelFormatRGBA8Unorm, cells);
  study::Bank bank(study::definitions[2]);
  CVMetalTextureCacheRef cache = nullptr;
  require(!CVMetalTextureCacheCreate(nullptr, nullptr, d, nullptr, &cache),
          @"Metal texture cache");
  auto url =
      [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"reel.mp4"]];
  auto asset = [AVURLAsset URLAssetWithURL:url options:nil];
  auto track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
  require(track != nil, @"Missing video");
  auto samples = [NSMutableArray array];
  auto quality = [NSMutableArray array];
  auto effects = [NSMutableArray array];
  auto names = @[
    @"clear", @"rgbDense", @"planes", @"thinY", @"thinUV", @"thinBoth",
    @"pairedDense", @"lattice", @"laneGrid", @"lane16", @"lane32"
  ];
  // Each slot maps to the original reduction. All variants use the same
  // five filters. Only the final draw changes between matched pairs.
  constexpr unsigned source[] = {0, 1, 2, 6, 9, 7, 2, 1, 2, 6, 9, 7, 2, 2};
  if (cells)
    names = @[
      @"clear", @"rgbDense", @"planes", @"pairedDense", @"lane16", @"lattice",
      @"triangle", @"cellRGB", @"cellPlanes", @"cellPaired", @"cell16", @"cellGrid",
      @"planeDraw", @"boundedDraw"
    ];
  auto pairs = [NSMutableArray array];
  std::mt19937 rng(317);
  // Three independent decodes. Use the same decoded frame for each method,
  // randomize order and time dispatches without CPU readback in the interval.
  const int modes = cells ? 13 : 10;
  const int jobs = cells ? modes + 1 : 2 * modes + 1;
  require(names.count == modes + 1, @"Method labels");
  std::vector<std::vector<int>> previous(modes + 1);
  for (int round = 0; round < 4; ++round)
    @autoreleasepool {
      auto reader = [[AVAssetReader alloc] initWithAsset:asset error:&error];
      require(reader != nil, error.description);
      auto output = [AVAssetReaderTrackOutput
          assetReaderTrackOutputWithTrack:track
                           outputSettings:@{
                             (__bridge id)kCVPixelBufferPixelFormatTypeKey : @(
                                 kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                             (__bridge id)
                             kCVPixelBufferMetalCompatibilityKey : @YES,
                             (__bridge id)
                             kCVPixelBufferIOSurfacePropertiesKey : @{}
                           }];
      output.alwaysCopiesSampleData = NO;
      [reader addOutput:output];
      require([reader startReading], reader.error.description);
      double last = -1;
      for (int index = 0; index < 128; ++index)
        @autoreleasepool {
          auto buf = [output copyNextSampleBuffer];
          require(buf != nullptr, reader.error.description ?: @"Early EOF");
          auto image = CMSampleBufferGetImageBuffer(buf);
          double pts =
              CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buf));
          require(pts > last && CVPixelBufferGetWidth(image) == W &&
                      CVPixelBufferGetHeight(image) == H &&
                      CVPixelBufferGetPixelFormatType(image) ==
                          kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                  @"Unexpected frame");
          last = pts;
          CVMetalTextureRef planes[2] = {};
          for (int i = 0; i < 2; ++i)
            require(!CVMetalTextureCacheCreateTextureFromImage(
                        nullptr, cache, image, nullptr,
                        i ? MTLPixelFormatRG8Unorm : MTLPixelFormatR8Unorm,
                        W >> i, H >> i, i, &planes[i]),
                    @"CVMetalTexture");
          Tex y = CVMetalTextureGetTexture(planes[0]),
              uv = CVMetalTextureGetTexture(planes[1]);
          auto run = [&](unsigned slot, bool full) {
            unsigned mode = cells ? source[slot] : slot;
            auto cb = [queue commandBuffer];
            auto enc = [cb computeCommandEncoder];
            auto dispatch = [&](PS ps, std::initializer_list<Tex> textures,
                                int w, int h, int depth) {
              [enc setComputePipelineState:ps];
              int i = 0;
              for (auto tex : textures)
                [enc setTexture:tex atIndex:i++];
              [enc dispatchThreads:MTLSizeMake(w, h, depth)
                  threadsPerThreadgroup:MTLSizeMake(ps == means ? 32 : 8,
                                                    ps == means ? 1 : 8, 1)];
            };
            if (mode == 1)
              dispatch(convert, {y, uv, copy}, W, H, 1);
            if (mode) {
              [enc setBytes:&mode length:4 atIndex:0];
              if (mode >= 8)
                dispatch(compact, {y, uv, grid}, X, Y, 1);
              else
                dispatch(means, {y, uv, copy, grid}, X * 32, Y, 1);
              [enc setBytes:&bank length:sizeof(bank) atIndex:0];
              dispatch(horizontal, {grid, tmp}, X, Y, 5);
              dispatch(vertical, {tmp, atlas}, X, Y, 5);
            }
            const bool raster = cells && slot >= 6 && slot <= 11;
            float time = pts;
            if (full && !raster) {
              [enc setBytes:&mode length:4 atIndex:0];
              [enc setBytes:&time length:4 atIndex:1];
              if (cells && slot >= 12)
                dispatch(slot == 12 ? planeDraw : boundedDraw, {y, uv, atlas, out}, W, H, 1);
              else
                dispatch(compose, {y, uv, copy, atlas, out}, W, H, 1);
            }
            [enc endEncoding];
            if (full && raster) {
              auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
              pass.colorAttachments[0].texture = out;
              pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
              pass.colorAttachments[0].storeAction = MTLStoreActionStore;
              auto renderer = [cb renderCommandEncoderWithDescriptor:pass];
              [renderer setRenderPipelineState:slot == 6 ? pixel : instance];
              [renderer setFragmentTexture:y atIndex:0];
              [renderer setFragmentTexture:uv atIndex:1];
              [renderer setFragmentTexture:copy atIndex:2];
              [renderer setFragmentTexture:atlas atIndex:3];
              if (slot == 6) {
                [renderer setFragmentBytes:&time length:4 atIndex:0];
                [renderer drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
              } else {
                [renderer setVertexBytes:&time length:4 atIndex:0];
                [renderer setFragmentBytes:&mode length:4 atIndex:1];
                [renderer drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0
                             vertexCount:4 instanceCount:50];
              }
              [renderer endEncoding];
            }
            [cb commit];
            [cb waitUntilCompleted];
            require(cb.status == MTLCommandBufferStatusCompleted,
                    cb.error.description);
            double us = (cb.GPUEndTime - cb.GPUStartTime) * 1e6;
            require(us > 0 && std::isfinite(us), @"GPU timestamps unavailable");
            return us;
          };
          if (round < 3) {
            std::vector<int> order(jobs);
            std::iota(order.begin(), order.end(), 0);
            std::shuffle(order.begin(), order.end(), rng);
            auto times = [NSMutableArray array];
            for (int k = 0; k < jobs; ++k)
              [times addObject:@0];
            for (int k : order)
              times[k] = @(run(k <= modes ? k : k - modes, k <= modes));
            if (index >= 16)
              [samples addObject:@{
                @"round" : @(round),
                @"frame" : @(index),
                @"pts" : @(pts),
                @"gpuUs" : times,
                @"thermal" : @(NSProcessInfo.processInfo.thermalState)
              }];
          } else {
            // Fourth decode for RGB and motion probes only. Compare every
            // guarded texel at every stored strength, then the complete
            // rendered surface on both sides of each hard cut.
            std::vector<int> ref(X * Y * 5 * 3);
            std::vector<_Float16> pixels(X * Y * 5 * 4);
            std::vector<uint8_t> reference, actual, dense;
            if (cells) {
              dense.resize(W * H * 4);
              actual.resize(W * H * 4);
            }
            bool check = index % 32 == 0 || index % 32 == 31;
            if (check) {
              reference.resize(W * H * 4);
              run(0, true);
              [out getBytes:reference.data()
                  bytesPerRow:W * 4
                   fromRegion:MTLRegionMake2D(0, 0, W, H)
                  mipmapLevel:0];
              actual.resize(W * H * 4);
            }
            for (int mode = 1; mode <= modes; mode++) {
              run(mode, true);
              [atlas getBytes:pixels.data()
                    bytesPerRow:X * 8
                  bytesPerImage:X * Y * 8
                     fromRegion:MTLRegionMake3D(0, 0, 0, X, Y, 5)
                    mipmapLevel:0
                          slice:0];
              int peak = 0, change = 0, sum = 0, diff = 0, screen = -1;
              if (index == 0)
                previous[mode].resize(ref.size());
              for (int j = 0; j < int(ref.size()); j++) {
                float v = pixels[4 * (j / 3) + j % 3];
                require(std::isfinite(v) && v >= 0 && v <= 1.01f,
                        @"Invalid atlas");
                int u = static_cast<int>(std::lround(255 * v));
                if (mode == 1)
                  ref[j] = u;
                int e = u - ref[j],
                    delta = index ? std::abs(e - previous[mode][j]) : 0;
                previous[mode][j] = e;
                peak = std::max(peak, std::abs(e));
                sum += std::abs(e);
                change = std::max(change, delta);
                diff += delta;
              }
              // Compare the same dense reduction across the different draw
              // pipelines at every frame, including the interior of shots.
              if (cells && (mode == 2 || mode == 6 || mode == 8 || mode >= 12)) {
                [out getBytes:mode == 2 ? dense.data() : actual.data()
                    bytesPerRow:W * 4
                     fromRegion:MTLRegionMake2D(0, 0, W, H)
                    mipmapLevel:0];
                if (mode != 2) {
                  int worst = 0, changed = 0;
                  for (int k = 0; k < W * H * 4; ++k) {
                    int delta = std::abs(actual[k] - dense[k]);
                    worst = std::max(worst, delta);
                    changed += delta != 0;
                  }
                  [pairs addObject:@[ @(index), @(mode), @(worst), @(changed) ]];
                }
              }
              if (check) {
                [out getBytes:actual.data()
                    bytesPerRow:W * 4
                     fromRegion:MTLRegionMake2D(0, 0, W, H)
                    mipmapLevel:0];
                if (mode == 1) {
                  int changed = 0;
                  for (int k = 0; k < W * H * 4; k += 4)
                    if (std::abs(actual[k] - reference[k]) > 2 ||
                        std::abs(actual[k + 1] - reference[k + 1]) > 2 ||
                        std::abs(actual[k + 2] - reference[k + 2]) > 2)
                      changed++;
                  [effects addObject:@[ @(index), @(changed) ]];
                  reference = actual;
                }
                screen = 0;
                for (int j = 0; j < W * H * 4; ++j)
                  screen = std::max(screen, std::abs(actual[j] - reference[j]));
              }
              [quality addObject:@[
                @(index), @(mode), @(sum), @(peak), @(diff), @(change),
                @(screen)
              ]];
            }
          }
          for (auto plane : planes)
            CFRelease(plane);
          CFRelease(buf);
        }
      auto extra = [output copyNextSampleBuffer];
      require(!extra && reader.status == AVAssetReaderStatusCompleted,
              @"Unexpected frame count or decode failure");
    }
  CFRelease(cache);
  NSMutableDictionary *result = [@{
    @"gpu" : d.name,
    @"os" : NSProcessInfo.processInfo.operatingSystemVersionString,
    @"methods" : names,
    @"samples" : samples,
    @"quality" : quality,
    @"effects" : effects,
    @"channels" : @(X * Y * 5 * 3)
  } mutableCopy];
  if (cells)
    result[@"pairs"] = pairs;
  return result;
}

static NSData *report(NSString *dir) {
  @try {
    return [NSJSONSerialization dataWithJSONObject:measure(dir)
                                           options:0
                                             error:nil];
  } @catch (NSException *e) {
    return
        [NSJSONSerialization dataWithJSONObject:@{@"error" : e.reason ?: e.name}
                                        options:0
                                          error:nil];
  }
}

#if TARGET_OS_IOS
@interface VideoApp : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation VideoApp
- (BOOL)application:(UIApplication *)app
    didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  app.idleTimerDisabled = YES;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData *data = report(NSBundle.mainBundle.resourcePath);
    NSURL *root =
        [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                             inDomains:NSUserDomainMask]
            .firstObject;
    NSURL *dir = [root URLByAppendingPathComponent:@"GameLoopResults"];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
                           withIntermediateDirectories:YES
                                            attributes:nil
                                                 error:nil];
    if ([data writeToURL:[dir URLByAppendingPathComponent:@"metal.json"]
              atomically:YES])
      dispatch_async(dispatch_get_main_queue(), ^{
        [app openURL:[NSURL URLWithString:@"firebase-game-loop-complete://"]
                      options:@{}
            completionHandler:nil];
      });
  });
  return YES;
}
- (BOOL)application:(UIApplication *)app
            openURL:(NSURL *)url
            options:(NSDictionary *)options {
  return [url.scheme isEqualToString:@"firebase-game-loop"];
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil,
                             NSStringFromClass(VideoApp.class));
  }
}
#else
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2)
      return 2;
    NSData *data = report([NSString stringWithUTF8String:argv[1]]);
    fwrite(data.bytes, 1, data.length, stdout);
    return 0;
  }
}
#endif
