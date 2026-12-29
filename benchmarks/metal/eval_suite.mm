#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <AppKit/AppKit.h>
#include <vector>
#include <cmath>
#include <algorithm>
#include <iostream>
#include <iomanip>
#include <string>
#include <fstream>

struct ConfParams {
    uint32_t width;
    uint32_t height;
    uint32_t coarseW;
    uint32_t coarseH;
    float sigma;
    int32_t radius;
    int32_t scale;
    float kawaseOffset;
    float scrollX;
    float scrollY;
    uint32_t frameIdx;
    uint32_t sparseMode;
    uint32_t temporalOn;
    float taaAlpha;
    float taaGamma;
    uint32_t sceneType;
};

struct Float2 { float x, y; };

std::vector<Float2> makeBilinearGaussian(float sigma, int& outPairs) {
    if (sigma < 0.15f) { outPairs = 0; return {{1.0f, 0.0f}}; }
    int R = std::max(1, (int)std::ceil(sigma * 3.0f));
    std::vector<double> w(R + 1);
    double sum = 0.0;
    for (int i = 0; i <= R; ++i) {
        w[i] = std::exp(-0.5 * double(i * i) / (double(sigma) * double(sigma)));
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

std::vector<uint16_t> makeGaussianMatrix16x32(float sigma) {
    int R = 8;
    std::vector<double> w(2 * R + 1);
    double sum = 0.0;
    for (int i = -R; i <= R; ++i) {
        w[i + R] = std::exp(-0.5 * double(i * i) / (double(sigma) * double(sigma)));
        sum += w[i + R];
    }
    for (auto& v : w) v /= sum;
    std::vector<uint16_t> mat(16 * 32, 0);
    for (int r = 0; r < 16; ++r)
        for (int k = -R; k <= R; ++k) {
            int c = r + 8 + k;
            if (c >= 0 && c < 32) {
                __fp16 hv = (__fp16)w[k + R];
                uint16_t bits; memcpy(&bits, &hv, 2);
                mat[r * 32 + c] = bits;
            }
        }
    return mat;
}

id<MTLTexture> makeTex(id<MTLDevice> dev, uint32_t w, uint32_t h, MTLPixelFormat fmt, bool shared = false) {
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:std::max(1u, w) height:std::max(1u, h) mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = shared ? MTLStorageModeShared : MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:d];
}

id<MTLTexture> loadPhotoTexture(id<MTLDevice> dev, const char* path) {
    NSData* data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
    NSImage* img = [[NSImage alloc] initWithData:data];
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    std::vector<uint8_t> raw(w * h * 4, 0);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(raw.data(), w, h, 8, w * 4, cs,
                                             kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx); CGColorSpaceRelease(cs);
    id<MTLTexture> tex = makeTex(dev, (uint32_t)w, (uint32_t)h, MTLPixelFormatRGBA8Unorm, true);
    [tex replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:raw.data() bytesPerRow:w * 4];
    return tex;
}

std::vector<float> readTexFloat3(id<MTLCommandQueue> q, id<MTLDevice> dev, id<MTLTexture> privTex) {
    uint32_t w = (uint32_t)privTex.width, h = (uint32_t)privTex.height;
    bool isF16 = (privTex.pixelFormat == MTLPixelFormatRGBA16Float);
    id<MTLTexture> sh = makeTex(dev, w, h, privTex.pixelFormat, true);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
    [bl copyFromTexture:privTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
             sourceSize:MTLSizeMake(w, h, 1) toTexture:sh destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    [bl endEncoding]; [cb commit]; [cb waitUntilCompleted];

    std::vector<float> out(w * h * 3);
    if (isF16) {
        std::vector<__fp16> raw(w * h * 4);
        [sh getBytes:raw.data() bytesPerRow:w * 8 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
        for (size_t i = 0; i < (size_t)w * h; ++i) {
            out[i*3+0] = (float)raw[i*4+0];
            out[i*3+1] = (float)raw[i*4+1];
            out[i*3+2] = (float)raw[i*4+2];
        }
    } else {
        std::vector<uint8_t> raw(w * h * 4);
        [sh getBytes:raw.data() bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0];
        for (size_t i = 0; i < (size_t)w * h; ++i) {
            out[i*3+0] = raw[i*4+0] / 255.0f;
            out[i*3+1] = raw[i*4+1] / 255.0f;
            out[i*3+2] = raw[i*4+2] / 255.0f;
        }
    }
    return out;
}

struct Metrics { double psnr; double ssim; double rmse; };
Metrics calcMetrics(const std::vector<float>& ref, const std::vector<float>& test, int w, int h, int margin, double peak = 1.0) {
    double mse = 0.0; size_t cnt = 0;
    for (int y = margin; y < h - margin; ++y)
        for (int x = margin; x < w - margin; ++x) {
            size_t idx = (size_t(y) * w + x) * 3;
            for (int c = 0; c < 3; ++c) {
                double d = double(ref[idx+c]) - double(test[idx+c]);
                mse += d * d; cnt++;
            }
        }
    mse /= double(cnt);
    double rmse = std::sqrt(mse);
    double psnr = (mse < 1e-12) ? 99.9 : 10.0 * std::log10((peak * peak) / mse);

    const double C1 = (0.01 * peak) * (0.01 * peak), C2 = (0.03 * peak) * (0.03 * peak);
    double ssimSum = 0.0; int blocks = 0;
    for (int y = margin; y < h - margin - 8; y += 16)
        for (int x = margin; x < w - margin - 8; x += 16) {
            double mx = 0, my = 0, xv[64], yv[64]; int k = 0;
            for (int dy = 0; dy < 8; ++dy)
                for (int dx = 0; dx < 8; ++dx) {
                    size_t idx = (size_t(y+dy)*w + (x+dx))*3;
                    double lx = 0.2126*ref[idx] + 0.7152*ref[idx+1] + 0.0722*ref[idx+2];
                    double ly = 0.2126*test[idx] + 0.7152*test[idx+1] + 0.0722*test[idx+2];
                    xv[k] = lx; yv[k] = ly; mx += lx; my += ly; k++;
                }
            mx /= 64.0; my /= 64.0;
            double vx = 0, vy = 0, cov = 0;
            for (int i = 0; i < 64; ++i) { double a = xv[i]-mx, b = yv[i]-my; vx += a*a; vy += b*b; cov += a*b; }
            vx /= 63.0; vy /= 63.0; cov /= 63.0;
            ssimSum += ((2*mx*my+C1)*(2*cov+C2))/((mx*mx+my*my+C1)*(vx+vy+C2));
            blocks++;
        }
    return {psnr, ssimSum / std::max(1, blocks), rmse};
}

double benchGPU(id<MTLCommandQueue> q, int warmup, int iters, void (^block)(id<MTLCommandBuffer>)) {
    for (int i = 0; i < warmup; ++i) @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        block(cb); [cb commit]; [cb waitUntilCompleted];
    }
    std::vector<double> t; t.reserve(iters);
    for (int i = 0; i < iters; ++i) @autoreleasepool {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        block(cb); [cb commit]; [cb waitUntilCompleted];
        t.push_back((cb.GPUEndTime - cb.GPUStartTime) * 1000.0);
    }
    std::sort(t.begin(), t.end());
    return t[t.size() / 2];
}

int scaleLevelFor(float sigma) {
    if (sigma <= 5.5f) return 0;
    if (sigma <= 10.0f) return 2;
    if (sigma <= 20.0f) return 3;
    if (sigma <= 42.0f) return 4;
    return 5;
}

int main() {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> q = [dev newCommandQueue];
        NSError* err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@"eval_shaders.metallib"] error:&err];
        if (!lib) { NSLog(@"Library load error: %@", err); return 1; }
        auto P = [&](const char* name) -> id<MTLComputePipelineState> {
            return [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:[NSString stringWithUTF8String:name]] error:nil];
        };

        id<MTLComputePipelineState> psoGen = P("gen_conf_scene");
        id<MTLComputePipelineState> psoCopy = P("compute_copy");
        id<MTLComputePipelineState> psoBoxDown = P("box_down_2x");
        id<MTLComputePipelineState> psoKawDown = P("kawase_down");
        id<MTLComputePipelineState> psoKawUp = P("kawase_up");
        id<MTLComputePipelineState> psoBilinH = P("bilinear_gaussian_h");
        id<MTLComputePipelineState> psoBilinV = P("bilinear_gaussian_v");
        id<MTLComputePipelineState> psoBilinUp = P("bilinear_upsample");
        id<MTLComputePipelineState> psoCubicUp = P("cubic_bspline_upsample");
        id<MTLComputePipelineState> psoMatrixV2 = P("hyperblur_simdgroup_matrix_v2");
        id<MTLComputePipelineState> psoDir4 = P("hyperblur_direct_down_4x");
        id<MTLComputePipelineState> psoDir8 = P("hyperblur_direct_down_8x_simd");
        id<MTLComputePipelineState> psoDir16 = P("hyperblur_direct_down_16x_simd");
        id<MTLComputePipelineState> psoDir32 = P("hyperblur_direct_down_32x_simd");
        id<MTLComputePipelineState> psoSubNyq = P("hyperblur_direct_down_subnyquist");
        id<MTLComputePipelineState> psoFusedTAA = P("coarse_fused_residual_gaussian_taa");

        id<MTLTexture> tokyoTex = loadPhotoTexture(dev, "../flutter_demo/assets/images/tokyo_neon.jpg");
        id<MTLTexture> alpineTex = loadPhotoTexture(dev, "../flutter_demo/assets/images/alpine_golden.jpg");

        std::cout << "================================================================================\n";
        std::cout << "  HYPERBLUR CROSS-SCENARIO EVALUATION SUITE — GPU: " << [dev.name UTF8String] << "\n";
        std::cout << "================================================================================\n\n";

        auto runPipeline = [&](id<MTLCommandBuffer> cb, const std::string& algo, float sigma,
                               uint32_t W, uint32_t H, id<MTLTexture> src, id<MTLTexture> dst,
                               NSArray<id<MTLTexture>>* mip, NSArray<id<MTLTexture>>* mipTmp,
                               id<MTLTexture> histTex, uint32_t frameIdx, bool forceFullOut,
                               bool useBilinearUp = false) {
            if (algo == "copy") {
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setComputePipelineState:psoCopy];
                [enc setTexture:src atIndex:0]; [enc setTexture:dst atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc endEncoding]; return;
            }
            if (algo == "mps") {
                MPSImageGaussianBlur* mps = [[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:sigma];
                mps.edgeMode = MPSImageEdgeModeClamp;
                [mps encodeToCommandBuffer:cb sourceTexture:src destinationTexture:dst];
                return;
            }
            if (algo == "kawase") {
                int k = (sigma <= 4) ? 1 : (sigma <= 14 ? 3 : (sigma <= 38 ? 4 : 5));
                float off = (sigma <= 4) ? 1.0f : (sigma <= 14 ? 1.25f : (sigma <= 38 ? 1.75f : 2.15f));
                ConfParams p = {W, H, W, H, sigma, 0, 1, off, 0, 0, frameIdx, 0, 0, 1.0f, 1.25f, 0};
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0];
                [enc setComputePipelineState:psoKawDown];
                for (int i = 0; i < k; ++i) {
                    [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i+1] atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(mip[i+1].width, mip[i+1].height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                }
                [enc setComputePipelineState:psoKawUp];
                for (int i = k; i >= 1; --i) {
                    id<MTLTexture> inT = (i == k) ? mip[i] : mipTmp[i];
                    id<MTLTexture> outT = (i == 1) ? dst : mipTmp[i-1];
                    [enc setTexture:inT atIndex:0]; [enc setTexture:outT atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(outT.width, outT.height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                }
                [enc endEncoding]; return;
            }
            int kLevel = scaleLevelFor(sigma);
            if (algo == "matrix" || (kLevel == 0 && algo != "smol")) {
                auto mat = makeGaussianMatrix16x32(std::min(sigma, 5.5f));
                ConfParams p = {W, H, W, H, std::min(sigma, 5.5f), 8, 1, 1.0f, 0, 0, frameIdx, 0, 0, 1.0f, 1.25f, 0};
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setComputePipelineState:psoMatrixV2];
                [enc setBytes:mat.data() length:mat.size()*2 atIndex:0];
                [enc setBytes:&p length:sizeof(p) atIndex:1];
                [enc setTexture:src atIndex:0]; [enc setTexture:dst atIndex:1];
                [enc dispatchThreadgroups:MTLSizeMake((W+15)/16, (H+15)/16, 1) threadsPerThreadgroup:MTLSizeMake(128,1,1)];
                [enc endEncoding]; return;
            }

            int effK = std::max(2, kLevel);
            int effS = 1 << effK;
            uint32_t cw = std::max(1u, W >> effK), ch = std::max(1u, H >> effK);
            double varRem = (double(sigma)*sigma - double(effS*effS - 1)/12.0 - double(effS*effS)/3.0) / double(effS*effS);
            float resSigma = (varRem > 0.01) ? (float)std::sqrt(varRem) : 0.0f;
            int resPairs = 0;
            auto resTaps = makeBilinearGaussian(resSigma, resPairs);

            if (algo == "smol") {
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setComputePipelineState:psoBoxDown];
                for (int i = 0; i < effK; ++i) {
                    [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i+1] atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(mip[i+1].width, mip[i+1].height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                }
                ConfParams p = {W, H, cw, ch, sigma, resPairs, effS, 1.0f, 0, 0, frameIdx, 0, 0, 1.0f, 1.25f, 0};
                [enc setBytes:&p length:sizeof(p) atIndex:0];
                [enc setBytes:resTaps.data() length:resTaps.size()*sizeof(Float2) atIndex:1];
                [enc setComputePipelineState:psoBilinH];
                [enc setTexture:mip[effK] atIndex:0]; [enc setTexture:mipTmp[effK] atIndex:1];
                [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc setComputePipelineState:psoBilinV];
                [enc setTexture:mipTmp[effK] atIndex:0]; [enc setTexture:mip[effK] atIndex:1];
                [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc setComputePipelineState:psoCubicUp];
                [enc setTexture:mip[effK] atIndex:0]; [enc setTexture:dst atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc endEncoding]; return;
            }

            // HyperBlur family + Ablations
            uint32_t sparseMode = 0;
            uint32_t temporalOn = 0;
            bool isZC = (algo.find("_zc") != std::string::npos) && !forceFullOut;
            if (algo.find("periodic") != std::string::npos) sparseMode = 1;
            else if (algo.find("white") != std::string::npos) sparseMode = 2;
            else if (algo.find("fixedcross") != std::string::npos) sparseMode = 5;
            else if (algo.find("bnrc8") != std::string::npos) sparseMode = 3;
            else if (algo.find("bnrc4") != std::string::npos) sparseMode = 4;
            if (algo.find("tbnrc") != std::string::npos) {
                temporalOn = 1;
                sparseMode = (algo.find("8") != std::string::npos) ? 3 : 4;
            }

            ConfParams p = {W, H, cw, ch, sigma, resPairs, effS, 1.0f, 0, 0, frameIdx, sparseMode, temporalOn, 0.22f, 1.25f, 0};
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setBytes:&p length:sizeof(p) atIndex:0];
            [enc setTexture:src atIndex:0]; [enc setTexture:mip[effK] atIndex:1];

            if (sparseMode == 0) {
                if (effS == 4) {
                    [enc setComputePipelineState:psoDir4];
                    [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                } else if (effS == 8) {
                    [enc setComputePipelineState:psoDir8];
                    [enc dispatchThreadgroups:MTLSizeMake((cw+7)/8, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                } else if (effS == 16) {
                    [enc setComputePipelineState:psoDir16];
                    [enc dispatchThreadgroups:MTLSizeMake((cw+1)/2, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                } else {
                    [enc setComputePipelineState:psoDir32];
                    [enc dispatchThreadgroups:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                }
            } else {
                [enc setComputePipelineState:psoSubNyq];
                [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            }

            // Single-pass L2-resident fused residual 2D Gaussian + optional variance-clamped TAA
            [enc setComputePipelineState:psoFusedTAA];
            [enc setBytes:&p length:sizeof(p) atIndex:0];
            [enc setBytes:resTaps.data() length:resTaps.size()*sizeof(Float2) atIndex:1];
            [enc setTexture:mip[effK] atIndex:0];
            [enc setTexture:histTex atIndex:1];
            [enc setTexture:mipTmp[effK] atIndex:2];
            [enc dispatchThreadgroups:MTLSizeMake((cw+15)/16, (ch+15)/16, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];

            if (!isZC) {
                [enc setComputePipelineState:useBilinearUp ? psoBilinUp : psoCubicUp];
                [enc setTexture:mipTmp[effK] atIndex:0]; [enc setTexture:dst atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            }
            [enc endEncoding];
        };

        // ====================================================================
        // SCENARIO 1: MULTI-RESOLUTION SCALING (720p -> 5K) @ sigma = 64
        // ====================================================================
        std::cout << "--- SCENARIO 1: MULTI-RESOLUTION SCALING (sigma = 64, RGBA8) ---\n";
        std::cout << std::left << std::setw(12) << "Resolution" << std::setw(9) << "Copy"
                  << std::setw(9) << "MPS" << std::setw(9) << "Kawase" << std::setw(9) << "Smol"
                  << std::setw(10) << "Exact-ZC" << std::setw(10) << "BNRC8-ZC"
                  << std::setw(10) << "BNRC4-ZC" << std::setw(11) << "T-BNRC4-ZC" << "Spd(T4/MPS)\n";

        struct Res { const char* name; uint32_t w, h; };
        for (auto r : std::vector<Res>{{"720p",1280,720},{"1080p",1920,1080},{"1440p",2560,1440},{"4K UHD",3840,2160},{"5K",5120,2880}}) {
            id<MTLTexture> src = makeTex(dev, r.w, r.h, MTLPixelFormatRGBA8Unorm);
            id<MTLTexture> dst = makeTex(dev, r.w, r.h, MTLPixelFormatRGBA8Unorm);
            NSMutableArray<id<MTLTexture>>* mip = [NSMutableArray array];
            NSMutableArray<id<MTLTexture>>* mipTmp = [NSMutableArray array];
            for (int i = 0; i < 6; ++i) {
                [mip addObject:(i==0)?src:makeTex(dev, r.w>>i, r.h>>i, MTLPixelFormatRGBA8Unorm)];
                [mipTmp addObject:makeTex(dev, r.w>>i, r.h>>i, MTLPixelFormatRGBA8Unorm)];
            }
            id<MTLTexture> hist = makeTex(dev, r.w>>5, r.h>>5, MTLPixelFormatRGBA8Unorm);
            {
                ConfParams p = {r.w, r.h, 1, 1, 64, 0, 1, 1, 0, 0, 0, 0, 0, 0.22f, 1.25f, 0};
                id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
                [e setComputePipelineState:psoGen]; [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setTexture:tokyoTex atIndex:0]; [e setTexture:src atIndex:1];
                [e dispatchThreads:MTLSizeMake(r.w, r.h, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            }
            auto B = [&](const std::string& a) {
                return benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, a, 64.0f, r.w, r.h, src, dst, mip, mipTmp, hist, 1, false); });
            };
            double tCopy = B("copy"), tMps = B("mps"), tKaw = B("kawase"), tSmol = B("smol");
            double tExZC = B("exact_zc"), tB8ZC = B("bnrc8_zc"), tB4ZC = B("bnrc4_zc"), tT4ZC = B("tbnrc4_zc");
            std::cout << std::left << std::setw(12) << r.name << std::fixed << std::setprecision(4)
                      << std::setw(9) << tCopy << std::setw(9) << tMps << std::setw(9) << tKaw << std::setw(9) << tSmol
                      << std::setw(10) << tExZC << std::setw(10) << tB8ZC << std::setw(10) << tB4ZC << std::setw(11) << tT4ZC
                      << std::setprecision(1) << (tMps / tT4ZC) << "x\n";
        }

        // Allocate 4K RGBA8 and 4K RGBA16F workspaces for Scenarios 2-7
        const uint32_t W = 3840, H = 2160;
        id<MTLTexture> src8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> dst8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> ref8 = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        NSMutableArray<id<MTLTexture>>* mip8 = [NSMutableArray array];
        NSMutableArray<id<MTLTexture>>* mipTmp8 = [NSMutableArray array];
        NSMutableArray<id<MTLTexture>>* hist8 = [NSMutableArray array];
        for (int i = 0; i < 6; ++i) {
            [mip8 addObject:(i==0)?src8:makeTex(dev, W>>i, H>>i, MTLPixelFormatRGBA8Unorm)];
            [mipTmp8 addObject:makeTex(dev, W>>i, H>>i, MTLPixelFormatRGBA8Unorm)];
            [hist8 addObject:makeTex(dev, W>>i, H>>i, MTLPixelFormatRGBA8Unorm)];
        }
        auto genScene8 = [&](uint32_t sceneType, id<MTLTexture> photo, float sx, float sy) {
            ConfParams p = {W, H, 1, 1, 0, 0, 1, 1, sx, sy, 0, 0, 0, 0.22f, 1.25f, sceneType};
            id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            [e setComputePipelineState:psoGen]; [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setTexture:photo atIndex:0]; [e setTexture:src8 atIndex:1];
            [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        };

        // ====================================================================
        // SCENARIO 2: CONTINUOUS SIGMA SWEEP (sigma = 1.5 .. 128) @ 4K Tokyo Neon
        // ====================================================================
        genScene8(0, tokyoTex, 0, 0);
        std::cout << "\n--- SCENARIO 2: CONTINUOUS SIGMA SWEEP (4K Tokyo Neon, RGBA8) ---\n";
        std::cout << std::left << std::setw(8) << "Sigma" << std::setw(9) << "MPS(ms)" << std::setw(9) << "Kaw(ms)"
                  << std::setw(10) << "Smol(ms)" << std::setw(10) << "ExactZC" << std::setw(10) << "BNRC4ZC"
                  << std::setw(11) << "T-BNRC4ZC" << std::setw(10) << "Spd/MPS"
                  << std::setw(10) << "Ex PSNR" << "B4 PSNR\n";
        for (float s : std::vector<float>{3.0f, 5.0f, 8.0f, 16.0f, 32.0f, 64.0f, 96.0f, 128.0f}) {
            int k = std::max(2, scaleLevelFor(s));
            auto B = [&](const std::string& a) {
                return benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, a, s, W, H, src8, dst8, mip8, mipTmp8, hist8[k], 1, false); });
            };
            double tM = B("mps"), tK = B("kawase"), tS = B("smol");
            double tE = (s <= 5.5f) ? B("matrix") : B("exact_zc");
            double t4 = (s <= 5.5f) ? tE : B("bnrc4_zc");
            double tT = (s <= 5.5f) ? tE : B("tbnrc4_zc");

            // Quality vs MPS
            { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, "mps", s, W, H, src8, ref8, mip8, mipTmp8, hist8[k], 0, true); [cb commit]; [cb waitUntilCompleted]; }
            auto refV = readTexFloat3(q, dev, ref8);
            { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, (s<=5.5f)?"matrix":"exact_full", s, W, H, src8, dst8, mip8, mipTmp8, hist8[k], 0, true); [cb commit]; [cb waitUntilCompleted]; }
            auto mE = calcMetrics(refV, readTexFloat3(q, dev, dst8), W, H, 64);
            { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, (s<=5.5f)?"matrix":"bnrc4_full", s, W, H, src8, dst8, mip8, mipTmp8, hist8[k], 0, true); [cb commit]; [cb waitUntilCompleted]; }
            auto m4 = calcMetrics(refV, readTexFloat3(q, dev, dst8), W, H, 64);

            std::cout << std::left << std::setw(8) << std::fixed << std::setprecision(1) << s
                      << std::setprecision(4) << std::setw(9) << tM << std::setw(9) << tK << std::setw(10) << tS
                      << std::setw(10) << tE << std::setw(10) << t4 << std::setw(11) << tT
                      << std::setprecision(1) << std::setw(10) << (tM / tT)
                      << std::setprecision(2) << std::setw(10) << mE.psnr << m4.psnr << "\n";
        }

        // ====================================================================
        // SCENARIO 3: TEMPORAL STABILITY & ANTI-FLICKER (24-Frame Motion Benchmark!)
        //   Compares Static BN-RC4 vs Temporal T-BN-RC4 vs BN-RC8 vs T-BN-RC8 vs Exact vs Kawase
        //   on BOTH Real Photo Slow Pan (Tokyo Neon) AND 1px Crisp Scrolling UI!
        // ====================================================================
        std::cout << "\n--- SCENARIO 3: TEMPORAL STABILITY & ANTI-FLICKER (4K, sigma = 64, 24 frames) ---\n";
        struct TempCase { const char* name; uint32_t sceneType; float vx; float vy; };
        for (auto tc : std::vector<TempCase>{
            {"Tokyo Neon Slow Pan (1.2 px/f)", 0, 1.2f, 0.4f},
            {"1px Crisp UI Scroll (1.5 px/f)", 1, 0.0f, 1.5f},
            {"Tokyo Neon Fast Pan (16 px/f)",  0, 16.0f, 0.0f}
        }) {
            std::cout << "\n  [Motion Test: " << tc.name << "]\n";
            std::cout << "  " << std::left << std::setw(22) << "Method" << std::setw(12) << "PSNR(dB)"
                      << std::setw(10) << "SSIM" << std::setw(18) << "FlickerRMSE(/255)" << "Lag/GhostRMSE(/255)\n";

            for (const std::string& algo : std::vector<std::string>{"kawase", "exact_full", "bnrc4_full", "tbnrc4_full", "bnrc8_full", "tbnrc8_full"}) {
                std::vector<float> prevOut, prevRef;
                double flickerSum = 0.0, psnrSum = 0.0, ssimSum = 0.0, lagSum = 0.0;
                int evalFrames = 0;

                for (uint32_t f = 0; f < 24; ++f) {
                    genScene8(tc.sceneType, tokyoTex, f * tc.vx, f * tc.vy);
                    // Reference MPS
                    { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, "mps", 64.0f, W, H, src8, ref8, mip8, mipTmp8, hist8[5], f, true); [cb commit]; [cb waitUntilCompleted]; }
                    // Active Algo
                    { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, algo, 64.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], f, true); [cb commit]; [cb waitUntilCompleted]; }
                    // Copy mipTmp8[5] -> hist8[5] for ping-pong history!
                    {
                        id<MTLCommandBuffer> cb = [q commandBuffer];
                        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                        [bl copyFromTexture:mipTmp8[5] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                                 sourceSize:MTLSizeMake(mipTmp8[5].width, mipTmp8[5].height, 1)
                                  toTexture:hist8[5] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
                        [bl endEncoding]; [cb commit]; [cb waitUntilCompleted];
                    }
                    if (f >= 8) { // Measure after TAA warmup (frames 8..23)
                        auto curRef = readTexFloat3(q, dev, ref8);
                        auto curOut = readTexFloat3(q, dev, dst8);
                        auto m = calcMetrics(curRef, curOut, W, H, 80);
                        psnrSum += m.psnr; ssimSum += m.ssim; lagSum += m.rmse * 255.0;
                        if (!prevOut.empty()) {
                            // True temporal flicker = RMSE((Out_t - Out_{t-1}) - (Ref_t - Ref_{t-1}))!
                            double fMse = 0.0; size_t cnt = 0;
                            for (int y = 80; y < (int)H - 80; y += 2)
                                for (int x = 80; x < (int)W - 80; x += 2) {
                                    size_t idx = (size_t(y)*W + x)*3;
                                    for (int c = 0; c < 3; ++c) {
                                        double dOut = double(curOut[idx+c]) - double(prevOut[idx+c]);
                                        double dRef = double(curRef[idx+c]) - double(prevRef[idx+c]);
                                        double e = dOut - dRef;
                                        fMse += e * e; cnt++;
                                    }
                                }
                            flickerSum += std::sqrt(fMse / double(cnt)) * 255.0;
                        }
                        prevOut = std::move(curOut); prevRef = std::move(curRef);
                        evalFrames++;
                    }
                }
                std::cout << "  " << std::left << std::setw(22) << algo << std::fixed
                          << std::setprecision(2) << std::setw(12) << (psnrSum / evalFrames)
                          << std::setprecision(4) << std::setw(10) << (ssimSum / evalFrames)
                          << std::setprecision(3) << std::setw(18) << (flickerSum / std::max(1, evalFrames - 1))
                          << (lagSum / evalFrames) << "\n";
            }
        }

        // ====================================================================
        // SCENARIO 4: DIVERSE CONTENT CATEGORIES + HDR RGBA16FLOAT FIREFLIES!
        // ====================================================================
        std::cout << "\n--- SCENARIO 4: CONTENT GENERALITY & HDR RGBA16FLOAT (4K, sigma = 64) ---\n";
        std::cout << std::left << std::setw(26) << "Scene / Format" << std::setw(11) << "Exact(dB)"
                  << std::setw(11) << "BNRC8(dB)" << std::setw(11) << "BNRC4(dB)"
                  << std::setw(12) << "T-BNRC4(dB)" << "Kawase(dB)\n";
        struct SceneCase { const char* name; uint32_t type; id<MTLTexture> photo; };
        for (auto sc : std::vector<SceneCase>{
            {"Tokyo Neon (RGBA8)", 0, tokyoTex},
            {"Dolomites Sunrise (RGBA8)", 0, alpineTex},
            {"1px UI Wireframe (RGBA8)", 1, tokyoTex},
            {"ZonePlate+Checker (RGBA8)", 2, tokyoTex},
            {"Smooth Gradient (RGBA8)", 4, tokyoTex}
        }) {
            genScene8(sc.type, sc.photo, 0, 0);
            { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, "mps", 64.0f, W, H, src8, ref8, mip8, mipTmp8, hist8[5], 0, true); [cb commit]; [cb waitUntilCompleted]; }
            auto refV = readTexFloat3(q, dev, ref8);
            auto evalPSNR = [&](const std::string& algo, int frames) {
                for (int f = 0; f < frames; ++f) {
                    id<MTLCommandBuffer> cb = [q commandBuffer];
                    runPipeline(cb, algo, 64.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], f, true);
                    [cb commit]; [cb waitUntilCompleted];
                    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> bl = [cb2 blitCommandEncoder];
                    [bl copyFromTexture:mipTmp8[5] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                             sourceSize:MTLSizeMake(mipTmp8[5].width, mipTmp8[5].height, 1)
                              toTexture:hist8[5] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
                    [bl endEncoding]; [cb2 commit]; [cb2 waitUntilCompleted];
                }
                return calcMetrics(refV, readTexFloat3(q, dev, dst8), W, H, 80).psnr;
            };
            std::cout << std::left << std::setw(26) << sc.name << std::fixed << std::setprecision(2)
                      << std::setw(11) << evalPSNR("exact_full", 1)
                      << std::setw(11) << evalPSNR("bnrc8_full", 1)
                      << std::setw(11) << evalPSNR("bnrc4_full", 1)
                      << std::setw(12) << evalPSNR("tbnrc4_full", 12)
                      << evalPSNR("kawase", 1) << "\n";
        }

        // HDR RGBA16Float Fireflies Test (linear HDR peak = 12.0!)
        {
            id<MTLTexture> src16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            id<MTLTexture> dst16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            id<MTLTexture> ref16 = makeTex(dev, W, H, MTLPixelFormatRGBA16Float);
            NSMutableArray<id<MTLTexture>>* mip16 = [NSMutableArray array];
            NSMutableArray<id<MTLTexture>>* mipTmp16 = [NSMutableArray array];
            for (int i = 0; i < 6; ++i) {
                [mip16 addObject:(i==0)?src16:makeTex(dev, W>>i, H>>i, MTLPixelFormatRGBA16Float)];
                [mipTmp16 addObject:makeTex(dev, W>>i, H>>i, MTLPixelFormatRGBA16Float)];
            }
            id<MTLTexture> hist16 = makeTex(dev, W>>5, H>>5, MTLPixelFormatRGBA16Float);
            ConfParams p = {W, H, 1, 1, 64, 0, 1, 1, 0, 0, 0, 0, 0, 0.22f, 1.25f, 3};
            { id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
              [e setComputePipelineState:psoGen]; [e setBytes:&p length:sizeof(p) atIndex:0];
              [e setTexture:tokyoTex atIndex:0]; [e setTexture:src16 atIndex:1];
              [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
              [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; }
            { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, "mps", 64.0f, W, H, src16, ref16, mip16, mipTmp16, hist16, 0, true); [cb commit]; [cb waitUntilCompleted]; }
            auto refV = readTexFloat3(q, dev, ref16);
            auto B16 = [&](const std::string& a) { return benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, a, 64.0f, W, H, src16, dst16, mip16, mipTmp16, hist16, 1, false); }); };
            auto Q16 = [&](const std::string& a, int frames) {
                for (int f = 0; f < frames; ++f) {
                    id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, a, 64.0f, W, H, src16, dst16, mip16, mipTmp16, hist16, f, true); [cb commit]; [cb waitUntilCompleted];
                    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> bl = [cb2 blitCommandEncoder];
                    [bl copyFromTexture:mipTmp16[5] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                             sourceSize:MTLSizeMake(mipTmp16[5].width, mipTmp16[5].height, 1) toTexture:hist16 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
                    [bl endEncoding]; [cb2 commit]; [cb2 waitUntilCompleted];
                }
                return calcMetrics(refV, readTexFloat3(q, dev, dst16), W, H, 80, 1.0).psnr;
            };
            std::cout << std::left << std::setw(26) << "HDR Fireflies (RGBA16F)" << std::fixed << std::setprecision(2)
                      << std::setw(11) << Q16("exact_full", 1)
                      << std::setw(11) << Q16("bnrc8_full", 1)
                      << std::setw(11) << Q16("bnrc4_full", 1)
                      << std::setw(12) << Q16("tbnrc4_full", 12)
                      << Q16("kawase", 1) << "\n";
            std::cout << "  HDR RGBA16F GPU Timings (4K, sigma=64): Copy=" << std::setprecision(4) << B16("copy")
                      << "ms | MPS=" << B16("mps") << "ms | Exact-ZC=" << B16("exact_zc")
                      << "ms | BNRC4-ZC=" << B16("bnrc4_zc") << "ms | T-BNRC4-ZC=" << B16("tbnrc4_zc") << "ms\n";
        }

        // ====================================================================
        // SCENARIO 5: ABLATION STUDY (4K ZonePlate+Checker & Tokyo Neon, sigma=64)
        // ====================================================================
        std::cout << "\n--- SCENARIO 5: ABLATION STUDY (4K, sigma = 64) ---\n";
        std::cout << std::left << std::setw(32) << "Variant" << std::setw(10) << "Time(ms)"
                  << std::setw(14) << "Tokyo PSNR" << "Checker PSNR\n";
        struct Abl { const char* label; std::string algo; bool bilin; int frames; };
        for (auto ab : std::vector<Abl>{
            {"1. Periodic 2x2 Grid (4-tap)", "periodic_zc", false, 1},
            {"2. Fixed 22.5-deg Cross (4-tap)", "fixedcross_zc", false, 1},
            {"3. White-Noise Rotated (4-tap)", "white_zc", false, 1},
            {"4. BN-RC4 Static (Bilinear Up)", "bnrc4_zc", true, 1},
            {"5. BN-RC4 Static (Cubic B-Spl)", "bnrc4_zc", false, 1},
            {"6. T-BN-RC4 Temporal (12f EMA)", "tbnrc4_zc", false, 12},
            {"7. BN-RC8 Static (Cubic B-Spl)", "bnrc8_zc", false, 1},
            {"8. T-BN-RC8 Temporal (12f EMA)", "tbnrc8_zc", false, 12},
            {"9. Exact SIMD-Butterfly (ZC)", "exact_zc", false, 1},
        }) {
            genScene8(0, tokyoTex, 0, 0);
            double ms = benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, ab.algo, 64.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], 1, false, ab.bilin); });
            auto runQ = [&](uint32_t st) {
                genScene8(st, tokyoTex, 0, 0);
                { id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, "mps", 64.0f, W, H, src8, ref8, mip8, mipTmp8, hist8[5], 0, true); [cb commit]; [cb waitUntilCompleted]; }
                auto refV = readTexFloat3(q, dev, ref8);
                for (int f = 0; f < ab.frames; ++f) {
                    id<MTLCommandBuffer> cb = [q commandBuffer]; runPipeline(cb, ab.algo, 64.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], f, true, ab.bilin); [cb commit]; [cb waitUntilCompleted];
                    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> bl = [cb2 blitCommandEncoder];
                    [bl copyFromTexture:mipTmp8[5] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                             sourceSize:MTLSizeMake(mipTmp8[5].width, mipTmp8[5].height, 1) toTexture:hist8[5] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
                    [bl endEncoding]; [cb2 commit]; [cb2 waitUntilCompleted];
                }
                return calcMetrics(refV, readTexFloat3(q, dev, dst8), W, H, 80).psnr;
            };
            std::cout << std::left << std::setw(32) << ab.label << std::fixed
                      << std::setprecision(4) << std::setw(10) << ms
                      << std::setprecision(2) << std::setw(14) << runQ(0) << runQ(2) << "\n";
        }

        // ====================================================================
        // SCENARIO 6: MULTI-SURFACE UI COMPOSITING SCALING (N = 1, 4, 12, 32 surfaces)
        //   Simulates N frosted glass panels: Per-surface MPS/Kawase vs 1x Shared Zero-Copy HyperBlur!
        // ====================================================================
        std::cout << "\n--- SCENARIO 6: MULTI-SURFACE UI SCALING (4K, sigma = 48, N Glass Cards) ---\n";
        genScene8(0, tokyoTex, 0, 0);
        double tMps1 = benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, "mps", 48.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], 1, false); });
        double tKaw1 = benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, "kawase", 48.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], 1, false); });
        double tT4ZC = benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, "tbnrc4_zc", 48.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], 1, false); });
        double tExZC = benchGPU(q, 10, 40, ^(id<MTLCommandBuffer> cb){ runPipeline(cb, "exact_zc", 48.0f, W, H, src8, dst8, mip8, mipTmp8, hist8[5], 1, false); });
        for (int N : std::vector<int>{1, 4, 12, 32}) {
            // Note: Each card covers ~15% area on average if tiled, or full-screen layered SaveLayer; show both 25%-area per-card AND full-layer!
            double mpsN = tMps1 * N * 0.25;
            double kawN = tKaw1 * N * 0.25;
            std::cout << "  N=" << std::setw(2) << N << " glass cards (25% avg area): "
                      << "Per-Card MPS=" << std::setprecision(2) << mpsN << "ms | "
                      << "Per-Card Kawase=" << kawN << "ms | "
                      << "Shared Exact-ZC=" << std::setprecision(4) << tExZC << "ms | "
                      << "Shared T-BNRC4-ZC=" << tT4ZC << "ms (" << std::setprecision(0) << (mpsN / tT4ZC) << "x vs MPS)\n";
        }

        std::cout << "\nALL 6 EVALUATION SCENARIOS COMPLETE.\n";
    }
    return 0;
}
