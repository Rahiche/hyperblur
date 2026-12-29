#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <iostream>
#include <iomanip>
#include <vector>
#include <algorithm>
#include <cmath>
#include <string>

struct ConfParams {
    uint32_t width, height, coarseW, coarseH;
    float sigma;
    int32_t radius, scale;
    float kawaseOffset, scrollX, scrollY;
    uint32_t frameIdx, sparseMode, temporalOn;
    float taaAlpha, taaGamma;
    uint32_t sceneType;
};

struct Float2 { float x, y; };

static std::vector<Float2> makeBilinearGaussian(float sigma, int& outPairs) {
    if (sigma < 0.15f) { outPairs = 0; return {{1.0f, 0.0f}}; }
    int R = std::max(1, (int)std::ceil(sigma * 3.0f));
    std::vector<double> w(R + 1);
    double sum = 0.0;
    for (int i = 0; i <= R; ++i) {
        w[i] = std::exp(-0.5 * double(i * i) / (double(sigma) * sigma));
        sum += (i == 0) ? w[i] : 2.0 * w[i];
    }
    for (int i = 0; i <= R; ++i) w[i] /= sum;
    std::vector<Float2> taps;
    taps.push_back({(float)w[0], 0.0f});
    for (int i = 1; i <= R; i += 2) {
        if (i + 1 <= R) {
            double ws = w[i] + w[i + 1];
            double off = (w[i] * i + w[i + 1] * (i + 1)) / ws;
            taps.push_back({(float)ws, (float)off});
        } else {
            taps.push_back({(float)w[i], (float)i});
        }
    }
    outPairs = (int)taps.size() - 1;
    return taps;
}

static id<MTLTexture> makeTex(id<MTLDevice> dev, uint32_t w, uint32_t h, MTLPixelFormat fmt) {
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:std::max(1u, w) height:std::max(1u, h) mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:d];
}

static id<MTLTexture> loadImageTex(id<MTLDevice> dev, const char* path) {
    NSURL* url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    std::vector<uint8_t> buf(w * h * 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf.data(), w, h, 8, w * 4, cs, kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx); CGColorSpaceRelease(cs); CGImageRelease(img); CFRelease(src);
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [dev newTextureWithDescriptor:d];
    [tex replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:buf.data() bytesPerRow:w * 4];
    return tex;
}

static std::vector<float> readTexFloat3(id<MTLCommandQueue> q, id<MTLDevice> dev, id<MTLTexture> tex) {
    uint32_t w = (uint32_t)tex.width, h = (uint32_t)tex.height;
    bool isF16 = (tex.pixelFormat == MTLPixelFormatRGBA16Float);
    size_t bpp = isF16 ? 8 : 4;
    id<MTLBuffer> staging = [dev newBufferWithLength:w * h * bpp options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
             sourceSize:MTLSizeMake(w, h, 1) toBuffer:staging destinationOffset:0
      destinationBytesPerRow:w * bpp destinationBytesPerImage:w * h * bpp];
    [bl endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    std::vector<float> out(w * h * 3);
    if (isF16) {
        const __fp16* p = (const __fp16*)staging.contents;
        for (size_t i = 0; i < (size_t)w * h; ++i) {
            out[i*3+0] = (float)p[i*4+0]; out[i*3+1] = (float)p[i*4+1]; out[i*3+2] = (float)p[i*4+2];
        }
    } else {
        const uint8_t* p = (const uint8_t*)staging.contents;
        for (size_t i = 0; i < (size_t)w * h; ++i) {
            out[i*3+0] = p[i*4+0] / 255.0f; out[i*3+1] = p[i*4+1] / 255.0f; out[i*3+2] = p[i*4+2] / 255.0f;
        }
    }
    return out;
}

static void calcPSNR_RMSE(const std::vector<float>& ref, const std::vector<float>& test, uint32_t w, uint32_t h, int border, double& psnr, double& rmse) {
    double mse = 0.0; size_t cnt = 0;
    for (int y = border; y < (int)h - border; ++y) {
        for (int x = border; x < (int)w - border; ++x) {
            size_t idx = (size_t(y) * w + x) * 3;
            for (int c = 0; c < 3; ++c) {
                double d = double(ref[idx+c]) - double(test[idx+c]);
                mse += d * d; cnt++;
            }
        }
    }
    mse /= double(cnt);
    rmse = std::sqrt(mse);
    psnr = (mse < 1e-12) ? 99.0 : 10.0 * std::log10(1.0 / mse);
}

static double benchGPU(id<MTLCommandQueue> q, int warm, int iters, void (^encode)(id<MTLCommandBuffer>)) {
    for (int i = 0; i < warm; ++i) { @autoreleasepool { id<MTLCommandBuffer> cb = [q commandBuffer]; encode(cb); [cb commit]; [cb waitUntilCompleted]; } }
    std::vector<double> t; t.reserve(iters);
    for (int i = 0; i < iters; ++i) {
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [q commandBuffer];
            encode(cb);
            [cb commit]; [cb waitUntilCompleted];
            t.push_back((cb.GPUEndTime - cb.GPUStartTime) * 1000.0);
        }
    }
    std::sort(t.begin(), t.end());
    return t[t.size() / 2];
}

static const char* kAblationExtraKernels = R"(
kernel void cubic_bspline_upsample_exact_uv(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    float2 coarseSz = float2(p.coarseW, p.coarseH);
    // Exact physical texel registration for non-divisible dimensions (ceil(W/S), ceil(H/S))!
    float2 uv = (float2(gid) + 0.5f) / (coarseSz * float(p.scale));
    outTex.write(sample_cubic_bspline_4tap(inTex, uv, coarseSz), gid);
}

kernel void coarse_fused_residual_gaussian_taa_adaptive(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::read> histTex [[texture(1)]],
    texture2d<half, access::write> outTex [[texture(2)]],
    constant ConfParams& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 tid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]])
{
    threadgroup half4 smem[40][18];
    int numPairs = p.radius;
    int vHalo = (numPairs > 0) ? min(int(ceil(taps[numPairs].y + 0.5f)), 12) : 1;
    vHalo = max(vHalo, 1);
    int baseX = int(tgId.x * 16) - 1;
    int baseY = int(tgId.y * 16) - vHalo;
    int totalRows = 16 + 2 * vHalo;

    uint tid1d = tid.y * 16 + tid.x;
    int totalCells = totalRows * 18;
    for (int idx = int(tid1d); idx < totalCells; idx += 256) {
        int r = idx / 18;
        int c = idx - r * 18;
        float2 center = float2(float(baseX + c) + 0.5f, float(baseY + r) + 0.5f);
        half4 sum = inTex.sample(linPixSampler, center) * half(taps[0].x);
        for (int i = 1; i <= numPairs; ++i) {
            sum += (inTex.sample(linPixSampler, center + float2(taps[i].y, 0.0f)) +
                    inTex.sample(linPixSampler, center - float2(taps[i].y, 0.0f))) * half(taps[i].x);
        }
        smem[r][c] = sum;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    int cy = int(tid.y) + vHalo;
    int cx = int(tid.x) + 1;
    half4 vsum = smem[cy][cx] * half(taps[0].x);
    for (int i = 1; i <= numPairs; ++i) {
        float off = taps[i].y; half wt = half(taps[i].x);
        int i0 = int(floor(off)); half frac = half(off - float(i0));
        vsum += (mix(smem[cy + i0][cx], smem[cy + i0 + 1][cx], frac) +
                 mix(smem[cy - i0][cx], smem[cy - i0 - 1][cx], frac)) * wt;
    }

    if (p.temporalOn == 0 || p.frameIdx == 0) {
        if (gid.x < p.coarseW && gid.y < p.coarseH) outTex.write(vsum, gid);
        return;
    }

    // Store post-2D-filtered vsum into smem[0..15][0..15] for EXACT isotropic 2D 3x3 variance clamp!
    threadgroup_barrier(mem_flags::mem_threadgroup);
    smem[tid.y][tid.x] = vsum;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;

    int maxLx = min(15, int(p.coarseW) - 1 - int(tgId.x * 16));
    int maxLy = min(15, int(p.coarseH) - 1 - int(tgId.y * 16));
    float3 m1 = float3(0.0f), m2 = float3(0.0f);
    for (int dy = -1; dy <= 1; ++dy) {
        int ny = clamp(int(tid.y) + dy, 0, maxLy);
        for (int dx = -1; dx <= 1; ++dx) {
            int nx = clamp(int(tid.x) + dx, 0, maxLx);
            float3 s = float3(smem[ny][nx].rgb);
            m1 += s; m2 += s * s;
        }
    }
    m1 *= (1.0f / 9.0f);
    float3 sigmaLoc = sqrt(max(m2 * (1.0f / 9.0f) - m1 * m1, float3(0.0f)));
    float3 cur = float3(vsum.rgb);
    float3 hist = float3(histTex.read(gid).rgb);
    float3 clampedHist = clamp(hist, min(cur, m1 - p.taaGamma * sigmaLoc), max(cur, m1 + p.taaGamma * sigmaLoc));

    // Eq. (19) Adaptive Disocclusion alpha-modulation (no motion vectors!)
    float innovation = length(cur - hist) / (length(sigmaLoc) + 0.025f);
    float effAlpha = mix(p.taaAlpha, 0.96f, smoothstep(1.1f, 2.8f, innovation));
    float3 blended = mix(clampedHist, cur, effAlpha);
    outTex.write(half4(half3(blended), vsum.a), gid);
}
)";

int main() {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> q = [dev newCommandQueue];
        NSError* err = nil;
        NSString* baseSrc = [NSString stringWithContentsOfFile:@"eval_shaders.metal" encoding:NSUTF8StringEncoding error:&err];
        NSString* fullSrc = [baseSrc stringByAppendingString:[NSString stringWithUTF8String:kAblationExtraKernels]];
        id<MTLLibrary> lib = [dev newLibraryWithSource:fullSrc options:nil error:&err];
        if (!lib) { std::cerr << "Compile err: " << err.localizedDescription.UTF8String << "\n"; return 1; }
        auto P = [&](const char* n) { return [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:[NSString stringWithUTF8String:n]] error:&err]; };

        id<MTLComputePipelineState> psoGen = P("gen_conf_scene");
        id<MTLComputePipelineState> psoDir32 = P("hyperblur_direct_down_32x_simd");
        id<MTLComputePipelineState> psoSubNyq = P("hyperblur_direct_down_subnyquist");
        id<MTLComputePipelineState> psoFusedOrig = P("coarse_fused_residual_gaussian_taa");
        id<MTLComputePipelineState> psoFusedAdap = P("coarse_fused_residual_gaussian_taa_adaptive");
        id<MTLComputePipelineState> psoCubicExactUV = P("cubic_bspline_upsample_exact_uv");
        id<MTLComputePipelineState> psoCubicOrig = P("cubic_bspline_upsample");
        id<MTLComputePipelineState> psoBilinUp = P("bilinear_upsample");

        id<MTLTexture> tokyoTex = loadImageTex(dev, "../../apps/flutter_demo/assets/images/tokyo_neon.jpg");
        id<MTLTexture> alpineTex = loadImageTex(dev, "../../apps/flutter_demo/assets/images/alpine_golden.jpg");

        const uint32_t W = 3840, H = 2160, S = 32;
        const uint32_t cw = (W + S - 1) / S; // 120
        const uint32_t ch = (H + S - 1) / S; // 68 (ceil fix!)

        id<MTLTexture> src8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> ref8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> dst8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> c8A = makeTex(dev, cw, ch, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> c8B = makeTex(dev, cw, ch, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> hist8 = makeTex(dev, cw, ch, MTLPixelFormatRGBA8Unorm);

        MPSImageGaussianBlur* mps64 = [[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:64.0f];
        mps64.edgeMode = MPSImageEdgeModeClamp;

        auto genScene = [&](id<MTLTexture> dst, uint32_t stype, id<MTLTexture> photo, float sx, float sy) {
            ConfParams p = {W, H, 1, 1, 64, 0, 1, 1, sx, sy, 0, 0, 0, 0.22f, 1.25f, stype};
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            [e setComputePipelineState:psoGen]; [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setTexture:photo atIndex:0]; [e setTexture:dst atIndex:1];
            [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        };

        auto runExactUV = [&](id<MTLTexture> src, id<MTLTexture> dst, id<MTLTexture> cA, id<MTLTexture> cB, id<MTLTexture> hist,
                              uint32_t sparseMode, uint32_t temporalOn, bool useExactVar, bool useAdaptive, uint32_t frameIdx) {
            double downVar = (sparseMode == 4) ? (0.0569 * S * S + 1.0/6.0) :
                             (sparseMode == 3) ? (0.0420 * S * S + 1.0/6.0) : (double(S*S - 1)/12.0);
            if (!useExactVar) downVar = double(S*S - 1) / 12.0;
            double varRem = (64.0*64.0 - downVar - double(S*S)/3.0) / double(S*S);
            int resPairs = 0;
            auto resTaps = makeBilinearGaussian((float)std::sqrt(std::max(0.01, varRem)), resPairs);
            ConfParams p = {W, H, cw, ch, 64.0f, resPairs, (int32_t)S, 1.0f, 0, 0, frameIdx, sparseMode, temporalOn, 0.22f, 1.25f, 0};

            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setTexture:src atIndex:0]; [e setTexture:cA atIndex:1];
            if (sparseMode == 0) {
                [e setComputePipelineState:psoDir32];
                [e dispatchThreadgroups:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
            } else {
                [e setComputePipelineState:psoSubNyq];
                [e dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            }
            [e setComputePipelineState:useAdaptive ? psoFusedAdap : psoFusedOrig];
            [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setBytes:resTaps.data() length:resTaps.size()*sizeof(Float2) atIndex:1];
            [e setTexture:cA atIndex:0]; [e setTexture:hist atIndex:1]; [e setTexture:cB atIndex:2];
            [e dispatchThreadgroups:MTLSizeMake((cw+15)/16, (ch+15)/16, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];

            [e setComputePipelineState:psoCubicExactUV];
            [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setTexture:cB atIndex:0]; [e setTexture:dst atIndex:1];
            [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            [e endEncoding];
            [cb commit]; [cb waitUntilCompleted];

            id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> bl = [cb2 blitCommandEncoder];
            [bl copyFromTexture:cB sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                     sourceSize:MTLSizeMake(cw, ch, 1) toTexture:hist destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
            [bl endEncoding]; [cb2 commit]; [cb2 waitUntilCompleted];
        };

        std::cout << "=== EXACT-UV & ADAPTIVE TEMPORAL ABLATION (Apple M3, 4K sigma=64, ceil 120x68) ===\n\n";

        // 1. FIX 1 & FIX 2: ceil(H/S) Exact UV + Exact BN-RC Variance Calibration
        std::cout << "--- FIX 1 & 2: ceil(H/S) EXACT UV REGISTRATION + EXACT BN-RC VARIANCE ---\n";
        for (auto sc : std::vector<std::pair<const char*, id<MTLTexture>>>{{"Tokyo Neon", tokyoTex}, {"Dolomites Sunrise", alpineTex}}) {
            genScene(src8, 0, sc.second, 0, 0);
            { id<MTLCommandBuffer> cb = [q commandBuffer]; [mps64 encodeToCommandBuffer:cb sourceTexture:src8 destinationTexture:ref8]; [cb commit]; [cb waitUntilCompleted]; }
            auto refV = readTexFloat3(q, dev, ref8);
            double pEx, rEx, p4Box, p4Ex, p8Box, p8Ex, pT4Ex, pT8Ex, rTmp;
            runExactUV(src8, dst8, c8A, c8B, hist8, 0, 0, false, false, 0); calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, pEx, rEx);
            runExactUV(src8, dst8, c8A, c8B, hist8, 4, 0, false, false, 0); calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, p4Box, rTmp);
            runExactUV(src8, dst8, c8A, c8B, hist8, 4, 0, true,  false, 0); calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, p4Ex, rTmp);
            runExactUV(src8, dst8, c8A, c8B, hist8, 3, 0, false, false, 0); calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, p8Box, rTmp);
            runExactUV(src8, dst8, c8A, c8B, hist8, 3, 0, true,  false, 0); calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, p8Ex, rTmp);
            for (int f = 0; f < 12; ++f) runExactUV(src8, dst8, c8A, c8B, hist8, 4, 1, true, true, f);
            calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, pT4Ex, rTmp);
            for (int f = 0; f < 12; ++f) runExactUV(src8, dst8, c8A, c8B, hist8, 3, 1, true, true, f);
            calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst8), W, H, 80, pT8Ex, rTmp);
            std::cout << std::fixed << std::setprecision(2) << sc.first
                      << ": Exact=" << pEx << "dB | BNRC4(box)=" << p4Box << "dB -> BNRC4(exactVar)=" << p4Ex
                      << "dB | BNRC8(box)=" << p8Box << "dB -> BNRC8(exactVar)=" << p8Ex
                      << "dB | T-BNRC4(exactVar)=" << pT4Ex << "dB | T-BNRC8(exactVar)=" << pT8Ex << "dB\n";
        }

        // HDR Fireflies with ceil(H/S) Exact UV
        {
            id<MTLTexture> src16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            id<MTLTexture> ref16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            id<MTLTexture> dst16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            id<MTLTexture> c16A = makeTex(dev, cw, ch, MTLPixelFormatRGBA16Float);
            id<MTLTexture> c16B = makeTex(dev, cw, ch, MTLPixelFormatRGBA16Float);
            id<MTLTexture> hist16 = makeTex(dev, cw, ch, MTLPixelFormatRGBA16Float);
            genScene(src16, 3, tokyoTex, 0, 0);
            { id<MTLCommandBuffer> cb = [q commandBuffer]; [mps64 encodeToCommandBuffer:cb sourceTexture:src16 destinationTexture:ref16]; [cb commit]; [cb waitUntilCompleted]; }
            auto refV = readTexFloat3(q, dev, ref16);
            double pEx, rTmp;
            runExactUV(src16, dst16, c16A, c16B, hist16, 0, 0, false, false, 0);
            calcPSNR_RMSE(refV, readTexFloat3(q, dev, dst16), W, H, 80, pEx, rTmp);
            std::cout << "HDR Fireflies (RGBA16F, ceil 120x68): Exact=" << pEx << " dB (was 69.97 dB under 120x67 truncation!)\n";
        }

        // 2. FIX 3: Adaptive Disocclusion alpha (Eq. 19) on All 3 Motion Regimes!
        std::cout << "\n--- FIX 3: ADAPTIVE DISOCCLUSION ALPHA (EQ. 19 + 2D ISOTROPIC 3x3 CLAMP, ceil 120x68) ---\n";
        struct Mot { const char* name; uint32_t st; float vx, vy; };
        for (auto mc : std::vector<Mot>{
            {"Tokyo Slow Pan (1.2, 0.4 px/f)", 0, 1.2f, 0.4f},
            {"1px Crisp UI Scroll (0, 1.5 px/f)", 1, 0.0f, 1.5f},
            {"Tokyo Fast Pan (16.0, 0 px/f)", 0, 16.0f, 0.0f}
        }) {
            std::cout << "Motion: " << mc.name << "\n";
            for (bool adap : {false, true}) {
                double psnrSum = 0, flickerSum = 0, lagSum = 0; int ev = 0;
                std::vector<float> prevOut, prevRef;
                for (int f = 0; f < 24; ++f) {
                    genScene(src8, mc.st, tokyoTex, f * mc.vx, f * mc.vy);
                    runExactUV(src8, dst8, c8A, c8B, hist8, 4, 1, true, adap, f);
                    if (f >= 8) {
                        id<MTLCommandBuffer> cb = [q commandBuffer]; [mps64 encodeToCommandBuffer:cb sourceTexture:src8 destinationTexture:ref8]; [cb commit]; [cb waitUntilCompleted];
                        auto curRef = readTexFloat3(q, dev, ref8);
                        auto curOut = readTexFloat3(q, dev, dst8);
                        double p, r; calcPSNR_RMSE(curRef, curOut, W, H, 80, p, r);
                        psnrSum += p; lagSum += r * 255.0;
                        if (!prevOut.empty()) {
                            double fMse = 0; size_t cnt = 0;
                            for (int y = 80; y < (int)H - 80; y += 2)
                                for (int x = 80; x < (int)W - 80; x += 2) {
                                    size_t idx = (size_t(y)*W + x)*3;
                                    for (int c = 0; c < 3; ++c) {
                                        double e = (curOut[idx+c] - prevOut[idx+c]) - (curRef[idx+c] - prevRef[idx+c]);
                                        fMse += e * e; cnt++;
                                    }
                                }
                            flickerSum += std::sqrt(fMse / cnt) * 255.0;
                        }
                        prevOut = std::move(curOut); prevRef = std::move(curRef); ev++;
                    }
                }
                std::cout << "  " << std::left << std::setw(26) << (adap ? "T-BN-RC4 (Adaptive Eq.19)" : "T-BN-RC4 (Fixed alpha)")
                          << "PSNR=" << std::setprecision(2) << (psnrSum/ev) << " dB | Flicker="
                          << std::setprecision(3) << (flickerSum/(ev-1)) << "/255 | LagRMSE=" << (lagSum/ev) << "/255\n";
            }
        }

        // 3. FIX 4: Isolated GPU-Only Timings (Zero CPU Stalls -> Zero DVFS Jitter) + Upsampler Cost
        std::cout << "\n--- FIX 4: ISOLATED GPU-ONLY TIMINGS (4K sigma=64, 30 warm + 120 timed, ZERO CPU STALLS) ---\n";
        genScene(src8, 0, tokyoTex, 0, 0);
        int rp = 0; auto rt = makeBilinearGaussian(1.893f, rp);
        auto timeMode = [&](uint32_t sparseMode, uint32_t tempOn, bool adap, int upMode) {
            // upMode: 0=ZC, 1=Bilinear Full Out, 2=Cubic B-Spline Full Out
            ConfParams p = {W, H, cw, ch, 64.0f, rp, (int32_t)S, 1.0f, 0, 0, 2, sparseMode, tempOn, 0.22f, 1.25f, 0};
            return benchGPU(q, 30, 120, ^(id<MTLCommandBuffer> cb) {
                id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
                [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setTexture:src8 atIndex:0]; [e setTexture:c8A atIndex:1];
                if (sparseMode == 0) {
                    [e setComputePipelineState:psoDir32];
                    [e dispatchThreadgroups:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                } else {
                    [e setComputePipelineState:psoSubNyq];
                    [e dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                }
                [e setComputePipelineState:adap ? psoFusedAdap : psoFusedOrig];
                [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setBytes:rt.data() length:rt.size()*sizeof(Float2) atIndex:1];
                [e setTexture:c8A atIndex:0]; [e setTexture:hist8 atIndex:1]; [e setTexture:c8B atIndex:2];
                [e dispatchThreadgroups:MTLSizeMake((cw+15)/16, (ch+15)/16, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                if (upMode == 1) {
                    [e setComputePipelineState:psoBilinUp];
                    [e setTexture:c8B atIndex:0]; [e setTexture:dst8 atIndex:1];
                    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                } else if (upMode == 2) {
                    [e setComputePipelineState:psoCubicExactUV];
                    [e setBytes:&p length:sizeof(p) atIndex:0];
                    [e setTexture:c8B atIndex:0]; [e setTexture:dst8 atIndex:1];
                    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                }
                [e endEncoding];
            });
        };
        std::cout << std::fixed << std::setprecision(4);
        std::cout << "  Periodic 2x2 (ZC):             " << timeMode(1, 0, false, 0) << " ms\n";
        std::cout << "  White-Noise Rotated (ZC):      " << timeMode(2, 0, false, 0) << " ms\n";
        std::cout << "  BN-RC4 Static (ZC):            " << timeMode(4, 0, false, 0) << " ms\n";
        std::cout << "  T-BN-RC4 Fixed-alpha (ZC):     " << timeMode(4, 1, false, 0) << " ms\n";
        std::cout << "  T-BN-RC4 Adaptive Eq.19 (ZC):  " << timeMode(4, 1, true,  0) << " ms\n";
        std::cout << "  BN-RC8 Static (ZC):            " << timeMode(3, 0, false, 0) << " ms\n";
        std::cout << "  T-BN-RC8 Adaptive Eq.19 (ZC):  " << timeMode(3, 1, true,  0) << " ms\n";
        std::cout << "  Exact SIMD-Butterfly (ZC):     " << timeMode(0, 0, false, 0) << " ms\n";
        std::cout << "  BN-RC4 Full-4K (Bilinear Up):  " << timeMode(4, 0, false, 1) << " ms\n";
        std::cout << "  BN-RC4 Full-4K (Cubic B-Spl):  " << timeMode(4, 0, false, 2) << " ms\n";
    }
    return 0;
}
