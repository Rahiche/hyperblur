#import "include/hyperblur/HyperBlurPlugin.h"
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <VideoToolbox/VideoToolbox.h>
#import <simd/simd.h>
#include "VideoKernels.h"

namespace {
using Texture = id<MTLTexture>;
using Pipeline = id<MTLComputePipelineState>;
struct Config {
  simd_float2 weights[19], edge;
  simd_float4 rect;
  float radius;
  uint32_t fromCopy, fullRange, use601;
};
static_assert(sizeof(Config) == 192);
void require(bool ok, NSString *message) {
  if (!ok) @throw [NSException exceptionWithName:@"HyperBlurVideo" reason:message userInfo:nil];
}
void check(OSStatus status, NSString *message) {
  if (status) require(false, [NSString stringWithFormat:@"%@ (%d)", message, (int)status]);
}
struct Buffer {
  CVPixelBufferRef image = nullptr;
  CVMetalTextureRef views[2] = {};
  ~Buffer() {
    for (auto v : views)
      if (v) CFRelease(v);
    if (image) CVPixelBufferRelease(image);
  }
  Texture view(CVMetalTextureCacheRef cache, MTLPixelFormat format, size_t i = 0) {
    bool planar = CVPixelBufferIsPlanar(image);
    size_t width = planar ? CVPixelBufferGetWidthOfPlane(image, i) : CVPixelBufferGetWidth(image);
    size_t height =
        planar ? CVPixelBufferGetHeightOfPlane(image, i) : CVPixelBufferGetHeight(image);
    check(CVMetalTextureCacheCreateTextureFromImage(nullptr, cache, image, nullptr, format, width,
                                                    height, i, &views[i]),
          @"Metal texture mapping");
    Texture result = CVMetalTextureGetTexture(views[i]);
    require(result != nil, @"Unavailable Metal view");
    return result;
  }
};
void dispatchGrid(id<MTLComputeCommandEncoder> encoder, Pipeline p,
                  NSArray<id<MTLTexture>> *textures, const Config &cfg) {
  [encoder setComputePipelineState:p];
  NSUInteger i = 0;
  for (Texture t in textures) [encoder setTexture:t atIndex:i++];
  [encoder setBytes:&cfg length:sizeof(cfg) atIndex:0];
  Texture dest = textures.lastObject;
  [encoder dispatchThreads:MTLSizeMake(dest.width, dest.height, 1)
      threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
}
NSArray *compare(CVPixelBufferRef a, CVPixelBufferRef b) {
  check(CVPixelBufferLockBaseAddress(a, kCVPixelBufferLock_ReadOnly), @"Read direct");
  check(CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly), @"Read staged");
  long peak = 0, total = 0, large = 0, light = 0;
  for (size_t y = 0; y < CVPixelBufferGetHeight(a); y++) {
    auto x1 = (uint8_t *)CVPixelBufferGetBaseAddress(a) + y * CVPixelBufferGetBytesPerRow(a);
    auto x2 = (uint8_t *)CVPixelBufferGetBaseAddress(b) + y * CVPixelBufferGetBytesPerRow(b);
    for (size_t x = 0; x < CVPixelBufferGetWidth(a); x++)
      for (int c = 0; c < 3; c++) {
        int d = abs(x1[4 * x + c] - x2[4 * x + c]);
        light += x1[4 * x + c];
        total += d;
        if (d > peak) peak = d;
        if (d > 4) large++;
      }
  }
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferUnlockBaseAddress(a, kCVPixelBufferLock_ReadOnly);
  return @[ @(peak), @(total), @(large), @(light) ];
}
}  // namespace

@interface HBPrograms : NSObject {
 @public
  id<MTLDevice> device;
  id<MTLCommandQueue> queue;
  Pipeline stage, reduce, filter, finish;
}
@end

@implementation HBPrograms
- (instancetype)init {
  if ((self = [super init])) {
    device = MTLCreateSystemDefaultDevice();
    queue = [device newCommandQueue];
    require(queue != nil, @"Metal unavailable");
    NSError *error = nil;
    auto lib = [device newLibraryWithSource:[NSString stringWithUTF8String:HBMetal]
                                    options:nil
                                      error:&error];
    require(lib != nil, error.localizedDescription);
    auto compile = [&](NSString *name) {
      NSError *e = nil;
      auto p = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:name] error:&e];
      require(p != nil, e.localizedDescription);
      return p;
    };
    stage = compile(@"stageRGB");
    reduce = compile(@"reduce8");
    filter = compile(@"filterGrid");
    finish = compile(@"finishFrame");
  }
  return self;
}
@end

API_AVAILABLE(ios(17.0))
@interface HBPlayer : NSObject <FlutterTexture> {
  HBPrograms *_program;
  AVURLAsset *_asset;
  AVAssetTrack *_track;
  AVAssetReader *_reader;
  AVAssetReaderTrackOutput *_stream;
  VTDecompressionSessionRef _session;
  NSMutableArray *_packets;
  NSMutableDictionary<NSNumber *, id> *_decoded;
  CVMetalTextureCacheRef _cache;
  CVPixelBufferPoolRef _pool;
  CVPixelBufferRef _current, _nextOutput;
  BOOL _renderAhead;
  NSDictionary *_prepared;
  NSException *_deferred;
  Config _cfg;
  int _w, _h, _tw, _th;
  BOOL _compact;
  Texture _grid, _tmp, _blur, _copy;
}
@end

@implementation HBPlayer
- (void)dealloc {
  if (_nextOutput) CVPixelBufferRelease(_nextOutput);
  [_reader cancelReading];
  if (_session) {
    VTDecompressionSessionInvalidate(_session);
    CFRelease(_session);
  }
  if (_current) CVPixelBufferRelease(_current);
  if (_cache) CFRelease(_cache);
  if (_pool) CFRelease(_pool);
}
- (CVPixelBufferRef)copyPixelBuffer {
  @synchronized(self) {
    return _current ? CVPixelBufferRetain(_current) : nullptr;
  }
}
- (Texture)texture:(int)w height:(int)h {
  auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                              width:w
                                                             height:h
                                                          mipmapped:NO];
  d.storageMode = MTLStorageModePrivate;
  d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
  Texture t = [_program->device newTextureWithDescriptor:d];
  require(t != nil, @"Metal allocation failed");
  return t;
}

- (void)rewind {
  _deferred = nil;
  _prepared = nil;
  if (_nextOutput) {
    CVPixelBufferRelease(_nextOutput);
    _nextOutput = nullptr;
  }
  if (_session) {
    VTDecompressionSessionInvalidate(_session);
    CFRelease(_session);
    _session = nullptr;
  }
  [_reader cancelReading];
  _packets = [NSMutableArray array];
  _decoded = [NSMutableDictionary dictionary];
  NSError *error = nil;
  _reader = [AVAssetReader assetReaderWithAsset:_asset error:&error];
  require(_reader != nil, error.localizedDescription);
  _stream = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:_track outputSettings:nil];
  _stream.alwaysCopiesSampleData = NO;
  [_reader addOutput:_stream];
  require([_reader startReading], _reader.error.localizedDescription);
  CMFormatDescriptionRef format =
      (__bridge CMFormatDescriptionRef)_track.formatDescriptions.firstObject;
  NSDictionary *decoder = @{
    (__bridge NSString *)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder : @YES
  };
  NSDictionary *buffers = @{
    (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey :
        @(_cfg.fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                         : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
    (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
    (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}
  };
  check(VTDecompressionSessionCreate(nullptr, format, (__bridge CFDictionaryRef)decoder,
                                     (__bridge CFDictionaryRef)buffers, nullptr, &_session),
        @"Hardware AVC decoder");
  CFTypeRef enabled = nullptr;
  check(VTSessionCopyProperty(_session,
                              kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                              nullptr, &enabled),
        @"Hardware verification");
  bool hardware = enabled && CFEqual(enabled, kCFBooleanTrue);
  if (enabled) CFRelease(enabled);
  require(hardware, @"VideoToolbox did not use hardware");
}

- (NSMutableDictionary *)open:(NSDictionary *)args programs:(HBPrograms *)programs {
  _program = programs;
  _renderAhead = [args[@"renderAhead"] boolValue];
  _asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:args[@"path"]] options:nil];
  _track = [_asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
  require(_track && CGAffineTransformIsIdentity(_track.preferredTransform),
          @"Expected an upright video");
  CMFormatDescriptionRef format =
      (__bridge CMFormatDescriptionRef)_track.formatDescriptions.firstObject;
  require(format && CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264,
          @"Expected AVC");
  auto size = CMVideoFormatDescriptionGetDimensions(format);
  _w = size.width;
  _h = size.height;
  require(_w > 0 && _h > 0 && !((_w | _h) & 1), @"Expected even video dimensions");
  _compact = [args[@"mode"] isEqual:@"compact"];
  require(!_compact || !((_w | _h) & 7), @"Compact dimensions must be divisible by eight");
  int x = (_w + 7) / 8, y = (_h + 7) / 8;
  _tw = _compact ? x : _w;
  _th = _compact ? y : _h;
  CFTypeRef range =
      CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_FullRangeVideo);
  _cfg.fullRange = range && CFEqual(range, kCFBooleanTrue);
  CFTypeRef matrix =
      CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_YCbCrMatrix);
  _cfg.use601 = matrix ? CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4) : _h <= 576;
  require(!matrix || _cfg.use601 || CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
          @"Expected SDR BT.601 or BT.709");
  FlutterStandardTypedData *weights = args[@"taps"];
  require(weights.data.length == sizeof(_cfg.weights), @"Bad tap layout");
  memcpy(_cfg.weights, weights.data.bytes, sizeof(_cfg.weights));
  NSArray *r = args[@"rect"];
  for (int i = 0; i < 4; i++) _cfg.rect[i] = [r[i] floatValue] * (i % 2 ? _h : _w);
  _cfg.radius = [args[@"mode"] isEqual:@"panel"]
                    ? fminf([args[@"radius"] floatValue],
                            .5f * fminf(_cfg.rect.z - _cfg.rect.x, _cfg.rect.w - _cfg.rect.y))
                    : -1;
  [self rewind];
  check(CVMetalTextureCacheCreate(nullptr, nullptr, _program->device, nullptr, &_cache),
        @"Texture cache");
  NSDictionary *attrs = @{
    (__bridge NSString *)kCVPixelBufferWidthKey : @(_tw),
    (__bridge NSString *)kCVPixelBufferHeightKey : @(_th),
    (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
    (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
    (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{}
  };
  check(CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)attrs, &_pool),
        @"Texture pool");
  _grid = [self texture:x height:y];
  _tmp = [self texture:x height:y];
  if (!_compact) _blur = [self texture:x height:y];
  return [@{
    @"width" : @(_w),
    @"duration" : @(CMTIME_IS_NUMERIC(_track.timeRange.duration)
                        ? CMTimeConvertScale(_track.timeRange.duration, 1000000,
                                             kCMTimeRoundingMethod_RoundHalfAwayFromZero)
                              .value
                        : 0),
    @"height" : @(_h),
    @"textureWidth" : @(_tw),
    @"textureHeight" : @(_th),
    @"hardware" : @YES,
    @"decoder" : @"VideoToolbox AVC hardware",
    @"fps" : @(_track.nominalFrameRate > 0 ? _track.nominalFrameRate : 30)
  } mutableCopy];
}

// Look ahead in compressed packets only. Decode in decode order and
// retain a surface only if a B-frame must be presented before it.
- (NSNumber *)nextImage:(Buffer &)input {
  while (_packets.count < 17) {
    CMSampleBufferRef packet = [_stream copyNextSampleBuffer];
    if (!packet) {
      require(_reader.status != AVAssetReaderStatusFailed, _reader.error.localizedDescription);
      break;
    }
    if (CMSampleBufferGetNumSamples(packet) == 0 || CMSampleBufferGetTotalSampleSize(packet) == 0) {
      CFRelease(packet);
      continue;
    }
    [_packets addObject:CFBridgingRelease(packet)];
  }
  auto pts = [](CMSampleBufferRef sample) {
    return @(CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample), 1000000,
                                kCMTimeRoundingMethod_RoundHalfAwayFromZero)
                 .value);
  };
  NSNumber *first = [[_decoded.allKeys sortedArrayUsingSelector:@selector(compare:)] firstObject];
  for (id packet in _packets) {
    NSNumber *p = pts((__bridge CMSampleBufferRef)packet);
    if (!first || [p compare:first] == NSOrderedAscending) first = p;
  }
  if (!first) return nil;
  while (!_decoded[first]) {
    require(_packets.count > 0, @"Missing presentation frame");
    CMSampleBufferRef packet = (__bridge CMSampleBufferRef)_packets.firstObject;
    NSNumber *p = pts(packet);
    auto ready = dispatch_semaphore_create(0);
    __block OSStatus callback = 0;
    __block id image = nil;
    check(VTDecompressionSessionDecodeFrameWithOutputHandler(
              _session, packet, kVTDecodeFrame_EnableAsynchronousDecompression, nullptr,
              ^(OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef buffer, CMTime time,
                CMTime duration) {
                callback = status;
                image = (__bridge id)buffer;
                dispatch_semaphore_signal(ready);
              }),
          @"Decode");
    require(dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0,
            [NSString stringWithFormat:@"Decoder timeout at %@, size %zu", p,
                                       CMSampleBufferGetTotalSampleSize(packet)]);
    check(callback, [NSString stringWithFormat:@"Decoder output at %@", p]);
    require(image != nil, @"Empty decoded frame");
    _decoded[p] = image;
    [_packets removeObjectAtIndex:0];
  }
  input.image = CVPixelBufferRetain((__bridge CVPixelBufferRef)_decoded[first]);
  [_decoded removeObjectForKey:first];
  require(CVPixelBufferGetWidth(input.image) == _w && CVPixelBufferGetHeight(input.image) == _h &&
              CVPixelBufferGetPlaneCount(input.image) == 2,
          @"Unexpected decoder geometry");
  return first;
}

- (double)drawY:(Texture)y chroma:(Texture)c output:(Texture)out staged:(BOOL)staged {
  auto command = [_program->queue commandBuffer];
  auto e = [command computeCommandEncoder];
  _cfg.fromCopy = staged;
  if (staged) dispatchGrid(e, _program->stage, @[ y, c, _copy ], _cfg);
  dispatchGrid(e, _program->reduce, @[ y, c, staged ? _copy : y, _grid ], _cfg);
  simd_float2 axis = {1, 0};
  [e setBytes:&axis length:sizeof(axis) atIndex:1];
  dispatchGrid(e, _program->filter, @[ _grid, _tmp ], _cfg);
  axis = {0, 1};
  [e setBytes:&axis length:sizeof(axis) atIndex:1];
  dispatchGrid(e, _program->filter, @[ _tmp, _compact ? out : _blur ], _cfg);
  if (!_compact) dispatchGrid(e, _program->finish, @[ y, c, staged ? _copy : y, _blur, out ], _cfg);
  [e endEncoding];
  [command commit];
  [command waitUntilCompleted];
  require(command.status == MTLCommandBufferStatusCompleted, command.error.localizedDescription);
  return (command.GPUEndTime - command.GPUStartTime) * 1e6;
}

- (NSDictionary *)render:(NSDictionary *)args {
  BOOL pair = [args[@"pair"] boolValue], staged = [args[@"staged"] boolValue];
  if ((pair || staged) && !_copy) _copy = [self texture:_w height:_h];
  Buffer source, primary, secondary;
  auto start = CACurrentMediaTime();
  NSNumber *seek = args[@"seekUs"];
  if (seek) [self rewind];
  NSNumber *pts = [self nextImage:source];
  // Decode reference frames in order without filtering or publishing them.
  while (seek && pts && pts.longLongValue < seek.longLongValue) {
    CVPixelBufferRelease(source.image);
    source.image = nullptr;
    pts = [self nextImage:source];
  }
  if (!pts) return nil;
  auto y = source.view(_cache, MTLPixelFormatR8Unorm);
  auto c = source.view(_cache, MTLPixelFormatRG8Unorm, 1);
  NSMutableDictionary *info =
      [@{@"pts" : pts, @"acquire" : @((CACurrentMediaTime() - start) * 1e6)} mutableCopy];
  auto output = [&](Buffer &b) {
    check(CVPixelBufferPoolCreatePixelBuffer(nullptr, _pool, &b.image), @"Flutter output");
    return b.view(_cache, MTLPixelFormatBGRA8Unorm);
  };
  Texture t = output(primary);
  if (pair) {
    Texture other = output(secondary);
    for (int i = 0; i < 2; i++) {
      BOOL rgb = i == 0 ? staged : !staged;
      info[rgb ? @"copy" : @"direct"] = @([self drawY:y
                                               chroma:c
                                               output:rgb ? other : t
                                               staged:rgb]);
    }
    if ([args[@"check"] boolValue]) info[@"quality"] = compare(primary.image, secondary.image);
  } else
    [self drawY:y chroma:c output:t staged:staged];
  _nextOutput = CVPixelBufferRetain(primary.image);
  return info;
}

// Display transfers a retained pool buffer. A prefetched output is
// never exposed to Flutter's texture callback until the next request.
- (NSDictionary *)next:(NSDictionary *)args {
  if (!args[@"seekUs"] && _deferred) @throw _deferred;
  NSDictionary *result = args[@"seekUs"] || !_prepared ? [self render:args] : _prepared;
  _prepared = nil;
  if (!result) return nil;
  @synchronized(self) {
    if (_current) CVPixelBufferRelease(_current);
    _current = _nextOutput;
    _nextOutput = nullptr;
  }
  return result;
}

- (void)prepareNext {
  if (!_renderAhead || _prepared || _deferred) return;
  @try {
    double start = CACurrentMediaTime();
    NSDictionary *value = [self render:@{}];
    if (value)
      _prepared = @{
        @"pts" : value[@"pts"],
        @"prepUs" : @((long long)((CACurrentMediaTime() - start) * 1e6))
      };
  } @catch (NSException *failure) {
    _deferred = failure;
  }
}
@end

@implementation HyperBlurPlugin {
  __weak NSObject<FlutterTextureRegistry> *_textures;
  NSMutableDictionary *_players;
  HBPrograms *_programs;
  dispatch_queue_t _queue;
}
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  HyperBlurPlugin *instance = [HyperBlurPlugin new];
  instance->_textures = [registrar textures];
  instance->_players = [NSMutableDictionary dictionary];
  instance->_queue = dispatch_queue_create("org.hyperblur.video", DISPATCH_QUEUE_SERIAL);
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"org.hyperblur/video"
                                                              binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:instance channel:channel];
  [registrar publish:instance];
}
- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  for (NSNumber *key in _players) [_textures unregisterTexture:key.longLongValue];
  [_players removeAllObjects];
  _textures = nil;
}
- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if (@available(iOS 17.0, *)) {
    NSDictionary *args = call.arguments;
    NSNumber *key = args[@"id"];
    HBPlayer *player = key ? _players[key] : nil;
    BOOL open = [call.method isEqual:@"open"];
    if ([call.method isEqual:@"close"]) {
      if (player) {
        [_textures unregisterTexture:key.longLongValue];
        [_players removeObjectForKey:key];
      }
      result(nil);
      return;
    }
    if (!open && !player) {
      result([FlutterError errorWithCode:@"closed" message:@"No such video" details:nil]);
      return;
    }
    dispatch_async(_queue, ^{
      @autoreleasepool {
        @try {
          if (open) {
            if (!self->_programs) self->_programs = [HBPrograms new];
            HBPlayer *created = [HBPlayer new];
            NSMutableDictionary *info = [created open:args programs:self->_programs];
            dispatch_async(dispatch_get_main_queue(), ^{
              if (!self->_textures) return;
              NSNumber *n = @([self->_textures registerTexture:created]);
              info[@"id"] = n;
              self->_players[n] = created;
              result(info);
            });
          } else if ([call.method isEqual:@"rewind"]) {
            [player rewind];
            dispatch_async(dispatch_get_main_queue(), ^{
              result(nil);
            });
          } else if ([call.method isEqual:@"next"]) {
            NSDictionary *frame = [player next:args];
            dispatch_async(dispatch_get_main_queue(), ^{
              if (frame && self->_players[key] == player)
                [self->_textures textureFrameAvailable:key.longLongValue];
              result(frame);
            });
            if (frame) [player prepareNext];
          } else
            dispatch_async(dispatch_get_main_queue(), ^{
              result(FlutterMethodNotImplemented);
            });
        } @catch (NSException *e) {
          dispatch_async(dispatch_get_main_queue(), ^{
            result([FlutterError errorWithCode:@"video" message:e.reason details:nil]);
          });
        }
      }
    });
  } else
    result([FlutterError errorWithCode:@"unsupported"
                               message:@"Hardware verification requires iOS 17 or later"
                               details:nil]);
}
@end
