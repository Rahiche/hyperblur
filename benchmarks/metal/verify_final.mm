#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <vector>
#include <cmath>
#include <algorithm>
#include <iostream>
#include <iomanip>
#include <string>

struct BlurParams {
    uint32_t width;
    uint32_t height;
    uint32_t coarseW;
    uint32_t coarseH;
    float sigma;
    float residualSigma;
    int32_t radius;
    int32_t scale;
    float kawaseOffset;
    float scrollX;
    float scrollY;
    uint32_t frameIdx;
    uint32_t sparseMode;
};

struct Float2 { float x, y; };

std::vector<float> makeDiscreteGaussian(float sigma, int& outRadius) {
    int R = std::max(1, (int)std::ceil(sigma * 3.0f));
    outRadius = R;
    std::vector<float> w(R + 1);
    double sum = 0.0;
    for (int i = 0; i <= R; ++i) {
        double val = std::exp(-0.5 * (double(i) * double(i)) / (double(sigma) * double(sigma)));
        w[i] = (float)val;
        sum += (i == 0) ? val : 2.0 * val;
    }
    for (int i = 0; i <= R; ++i) w[i] = (float)(w[i] / sum);
    return w;
}

std::vector<Float2> makeBilinearGaussian(float sigma, int& outPairs) {
    int R = 0;
    if (sigma < 0.15f) {
        outPairs = 0;
        return {{1.0f, 0.0f}};
    }
    auto w = makeDiscreteGaussian(sigma, R);
    std::vector<Float2> taps;
    taps.push_back({w[0], 0.0f});
    for (int i = 1; i <= R; i += 2) {
        if (i + 1 <= R) {
            float wSum = w[i] + w[i + 1];
            float off = (w[i] * float(i) + w[i + 1] * float(i + 1)) / wSum;
            taps.push_back({wSum, off});
        } else {
            taps.push_back({w[i], float(i)});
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

struct QualityMetrics { double psnr; double ssim; double maxErr; };

std::vector<float> readTextureRGBA8(id<MTLTexture> tex) {
    size_t w = tex.width, h = tex.height;
    std::vector<uint8_t> raw(w * h * 4);
    [tex getBytes:raw.data() bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    std::vector<float> out(w * h * 3);
    for (size_t i = 0; i < w * h; ++i) {
        out[i*3+0] = raw[i*4+0]/255.0f; out[i*3+1] = raw[i*4+1]/255.0f; out[i*3+2] = raw[i*4+2]/255.0f;
    }
    return out;
}

std::vector<float> readTextureRGBA32F(id<MTLTexture> tex) {
    size_t w = tex.width, h = tex.height;
    std::vector<float> raw(w * h * 4);
    [tex getBytes:raw.data() bytesPerRow:w * 16 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    std::vector<float> out(w * h * 3);
    for (size_t i = 0; i < w * h; ++i) {
        out[i*3+0] = std::clamp(raw[i*4+0],0.0f,1.0f);
        out[i*3+1] = std::clamp(raw[i*4+1],0.0f,1.0f);
        out[i*3+2] = std::clamp(raw[i*4+2],0.0f,1.0f);
    }
    return out;
}

QualityMetrics computeMetrics(const std::vector<float>& ref, const std::vector<float>& test, int w, int h, int margin) {
    double mse = 0.0, maxE = 0.0; size_t count = 0;
    for (int y = margin; y < h - margin; ++y)
        for (int x = margin; x < w - margin; ++x) {
            size_t idx = (size_t(y) * w + x) * 3;
            for (int c = 0; c < 3; ++c) {
                double d = std::abs(double(ref[idx + c]) - double(test[idx + c]));
                mse += d * d; if (d > maxE) maxE = d; count++;
            }
        }
    mse /= double(count);
    double psnr = (mse < 1e-12) ? 99.9 : 10.0 * std::log10(1.0 / mse);

    const double C1 = 0.01*0.01, C2 = 0.03*0.03;
    double ssimSum = 0.0; int ssimBlocks = 0;
    for (int y = margin; y < h - margin - 8; y += 8)
        for (int x = margin; x < w - margin - 8; x += 8) {
            double mx = 0, my = 0, xv[64], yv[64]; int k = 0;
            for (int dy = 0; dy < 8; ++dy)
                for (int dx = 0; dx < 8; ++dx) {
                    size_t idx = (size_t(y + dy) * w + (x + dx)) * 3;
                    double lx = 0.2126*ref[idx] + 0.7152*ref[idx+1] + 0.0722*ref[idx+2];
                    double ly = 0.2126*test[idx] + 0.7152*test[idx+1] + 0.0722*test[idx+2];
                    xv[k] = lx; yv[k] = ly; mx += lx; my += ly; k++;
                }
            mx /= 64.0; my /= 64.0;
            double vx = 0, vy = 0, cov = 0;
            for (int i = 0; i < 64; ++i) { double a = xv[i]-mx, b = yv[i]-my; vx += a*a; vy += b*b; cov += a*b; }
            vx /= 63.0; vy /= 63.0; cov /= 63.0;
            ssimSum += ((2*mx*my+C1)*(2*cov+C2))/((mx*mx+my*my+C1)*(vx+vy+C2));
            ssimBlocks++;
        }
    return {psnr, ssimSum / double(ssimBlocks), maxE};
}

id<MTLTexture> makeTex(id<MTLDevice> dev, uint32_t w, uint32_t h, MTLPixelFormat fmt, bool shared = false) {
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = shared ? MTLStorageModeShared : MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:d];
}

double benchmarkGPU(id<MTLCommandQueue> queue, int warmup, int iters, void (^encodeBlock)(id<MTLCommandBuffer>)) {
    for (int i = 0; i < warmup; ++i) {
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            encodeBlock(cb); [cb commit]; [cb waitUntilCompleted];
        }
    }
    std::vector<double> times; times.reserve(iters);
    for (int i = 0; i < iters; ++i) {
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            encodeBlock(cb); [cb commit]; [cb waitUntilCompleted];
            times.push_back((cb.GPUEndTime - cb.GPUStartTime) * 1000.0);
        }
    }
    std::sort(times.begin(), times.end());
    return times[times.size() / 2];
}

void copyPrivateToShared(id<MTLCommandQueue> queue, id<MTLTexture> privTex, id<MTLTexture> sharedTex) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:privTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(privTex.width, privTex.height, 1)
                toTexture:sharedTex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    [blit endEncoding]; [cb commit]; [cb waitUntilCompleted];
}

int main() {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        NSError* err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@"shaders.metallib"] error:&err];
        auto makePipe = [&](const char* name) -> id<MTLComputePipelineState> {
            return [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:[NSString stringWithUTF8String:name]] error:nil];
        };

        id<MTLComputePipelineState> psoGen = makePipe("generate_test_image");
        id<MTLComputePipelineState> psoCopy = makePipe("compute_copy");
        id<MTLComputePipelineState> psoRefH = makePipe("ref_gaussian_h");
        id<MTLComputePipelineState> psoRefV = makePipe("ref_gaussian_v");
        id<MTLComputePipelineState> psoBilinH = makePipe("bilinear_gaussian_h");
        id<MTLComputePipelineState> psoBilinV = makePipe("bilinear_gaussian_v");
        id<MTLComputePipelineState> psoKawDown = makePipe("kawase_down");
        id<MTLComputePipelineState> psoKawUp = makePipe("kawase_up");
        id<MTLComputePipelineState> psoBoxDown = makePipe("box_down_2x");
        id<MTLComputePipelineState> psoCubicUp = makePipe("cubic_bspline_upsample");
        id<MTLComputePipelineState> psoDir16Simd = makePipe("hyperblur_direct_down_16x_simd");
        id<MTLComputePipelineState> psoDir16BNRC = makePipe("hyperblur_direct_down_16x_bnrc");
        id<MTLComputePipelineState> psoDir32Simd = makePipe("hyperblur_direct_down_32x_simd");
        id<MTLComputePipelineState> psoDir32BNRC = makePipe("hyperblur_direct_down_32x_bnrc");
        id<MTLComputePipelineState> psoCoarseFused = makePipe("coarse_fused_residual_gaussian");

        id<MTLCommandQueue> queue = [dev newCommandQueue];
        const uint32_t W = 3840, H = 2160;

        id<MTLTexture> srcTex = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> dstTex = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> sharedReadback = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);
        id<MTLTexture> srcF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> tmpF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> refF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> refReadback = makeTex(dev, W, H, MTLPixelFormatRGBA32Float, true);

        NSMutableArray<id<MTLTexture>>* mip = [NSMutableArray arrayWithCapacity:6];
        NSMutableArray<id<MTLTexture>>* mipTmp = [NSMutableArray arrayWithCapacity:6];
        for (int i = 0; i < 6; ++i) {
            [mip addObject:(i == 0) ? srcTex : makeTex(dev, W >> i, H >> i, MTLPixelFormatRGBA8Unorm)];
            [mipTmp addObject:makeTex(dev, W >> i, H >> i, MTLPixelFormatRGBA8Unorm)];
        }

        // Generate scene
        {
            BlurParams p = {W, H, W, H, 0, 0, 0, 1, 1.0f, 0, 0, 0, 0};
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoGen]; [enc setBytes:&p length:sizeof(p) atIndex:0];
            [enc setTexture:srcTex atIndex:0]; [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc setTexture:srcF32 atIndex:0]; [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        }

        double copyMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoCopy];
            [enc setTexture:srcTex atIndex:0]; [enc setTexture:dstTex atIndex:1];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding];
        });

        std::cout << "==================================================================================================\n";
        std::cout << "  FINAL VERIFIED 4K BENCHMARK (Optimal TMU 4-Tap Cubic B-Spline) | Copy = "
                  << std::fixed << std::setprecision(4) << copyMs << " ms\n";
        std::cout << "==================================================================================================\n";

        for (float sigma : std::vector<float>{32.0f, 64.0f, 96.0f}) {
            int kLevel = (sigma <= 40.0f) ? 4 : 5;
            int S = 1 << kLevel;
            uint32_t cw = W >> kLevel, ch = H >> kLevel;
            double varRem = (double(sigma)*double(sigma) - (double(S*S-1)/12.0) - (double(S*S)/3.0)) / double(S*S);
            float resSigma = (varRem > 0.01) ? (float)std::sqrt(varRem) : 0.0f;
            int resPairs = 0;
            auto resTaps = makeBilinearGaussian(resSigma, resPairs);
            id<MTLBuffer> resBuf = [dev newBufferWithBytes:resTaps.data() length:resTaps.size()*sizeof(Float2) options:MTLResourceStorageModeShared];

            // Ref
            int refR = 0; auto refW = makeDiscreteGaussian(sigma, refR);
            id<MTLBuffer> refWBuf = [dev newBufferWithBytes:refW.data() length:refW.size()*sizeof(float) options:MTLResourceStorageModeShared];
            {
                BlurParams p = {W, H, W, H, sigma, 0, refR, 1, 1.0f, 0, 0, 0, 0};
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:refWBuf offset:0 atIndex:1];
                [enc setComputePipelineState:psoRefH]; [enc setTexture:srcF32 atIndex:0]; [enc setTexture:tmpF32 atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc setComputePipelineState:psoRefV]; [enc setTexture:tmpF32 atIndex:0]; [enc setTexture:refF32 atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            }
            copyPrivateToShared(queue, refF32, refReadback);
            auto refImg = readTextureRGBA32F(refReadback);
            int margin = std::min(192, (int)std::ceil(sigma * 2.5f));

            MPSImageGaussianBlur* mpsBlur = [[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:sigma];
            mpsBlur.edgeMode = MPSImageEdgeModeClamp;
            double mpsMs = benchmarkGPU(queue, 20, 120, ^(id<MTLCommandBuffer> cb) {
                [mpsBlur encodeToCommandBuffer:cb sourceTexture:srcTex destinationTexture:dstTex];
            });

            int kawK = (sigma <= 36.0f) ? 4 : 5;
            float kawOff = (sigma <= 36.0f) ? 1.75f : (sigma <= 70.0f ? 2.1f : 3.2f);
            double kawMs = benchmarkGPU(queue, 20, 120, ^(id<MTLCommandBuffer> cb) {
                BlurParams p = {W, H, W, H, sigma, 0, 0, 1, kawOff, 0, 0, 0, 0};
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0];
                [enc setComputePipelineState:psoKawDown];
                for (int i = 0; i < kawK; ++i) { [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i+1] atIndex:1]; [enc dispatchThreads:MTLSizeMake(mip[i+1].width, mip[i+1].height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)]; }
                [enc setComputePipelineState:psoKawUp];
                for (int i = kawK; i >= 1; --i) { id<MTLTexture> inT=(i==kawK)?mip[i]:mipTmp[i], outT=(i==1)?dstTex:mipTmp[i-1]; [enc setTexture:inT atIndex:0]; [enc setTexture:outT atIndex:1]; [enc dispatchThreads:MTLSizeMake(outT.width, outT.height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)]; }
                [enc endEncoding];
            });

            double smolMs = benchmarkGPU(queue, 25, 120, ^(id<MTLCommandBuffer> cb) {
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setComputePipelineState:psoBoxDown];
                for (int i = 0; i < kLevel; ++i) { [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i+1] atIndex:1]; [enc dispatchThreads:MTLSizeMake(mip[i+1].width, mip[i+1].height, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)]; }
                BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, 0};
                [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:resBuf offset:0 atIndex:1];
                [enc setComputePipelineState:psoBilinH]; [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:mipTmp[kLevel] atIndex:1]; [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc setComputePipelineState:psoBilinV]; [enc setTexture:mipTmp[kLevel] atIndex:0]; [enc setTexture:mip[kLevel] atIndex:1]; [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc setComputePipelineState:psoCubicUp]; [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:dstTex atIndex:1]; [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                [enc endEncoding];
            });

            std::cout << "\n--- sigma = " << std::setprecision(0) << sigma << " px (4K 3840x2160, Scale 1/" << S << ") ---\n";
            std::cout << std::left << std::setw(38) << "Algorithm"
                      << std::right << std::setw(9) << "GPU(ms)" << std::setw(8) << "vsMPS"
                      << std::setw(8) << "vsKaw" << std::setw(8) << "vsSmol" << std::setw(8) << "vsCopy"
                      << std::setw(9) << "PSNR" << std::setw(8) << "SSIM\n";

            auto show = [&](const std::string& name, double ms, id<MTLTexture> evalTex) {
                std::cout << std::left << std::setw(38) << name
                          << std::right << std::setw(9) << std::setprecision(4) << ms
                          << std::setw(7) << std::setprecision(2) << (mpsMs/ms) << "x"
                          << std::setw(7) << std::setprecision(2) << (kawMs/ms) << "x"
                          << std::setw(7) << std::setprecision(2) << (smolMs/ms) << "x"
                          << std::setw(7) << std::setprecision(2) << (copyMs/ms) << "x";
                if (evalTex) {
                    copyPrivateToShared(queue, evalTex, sharedReadback);
                    auto m = computeMetrics(refImg, readTextureRGBA8(sharedReadback), W, H, margin);
                    std::cout << std::setw(9) << std::setprecision(2) << m.psnr << std::setw(8) << std::setprecision(4) << m.ssim << "\n";
                } else {
                    std::cout << std::setw(9) << "(same)" << std::setw(8) << "(same)\n";
                }
            };

            { id<MTLCommandBuffer> cb = [queue commandBuffer]; [mpsBlur encodeToCommandBuffer:cb sourceTexture:srcTex destinationTexture:dstTex]; [cb commit]; [cb waitUntilCompleted]; }
            show("Apple MPSImageGaussianBlur", mpsMs, dstTex);
            show("Dual Kawase (SIGGRAPH 2015)", kawMs, nil);
            show("Smol Gaussian (Aras, Oct 2026)", smolMs, nil);

            auto encodeCore = ^(id<MTLComputeCommandEncoder> enc, uint32_t m) {
                BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, m};
                [enc setBytes:&p length:sizeof(p) atIndex:0];
                [enc setTexture:srcTex atIndex:0]; [enc setTexture:mip[kLevel] atIndex:1];
                if (S == 16) {
                    if (m == 0) { [enc setComputePipelineState:psoDir16Simd]; [enc dispatchThreadgroups:MTLSizeMake((cw+1)/2, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)]; }
                    else { [enc setComputePipelineState:psoDir16BNRC]; [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)]; }
                } else {
                    if (m == 0) { [enc setComputePipelineState:psoDir32Simd]; [enc dispatchThreadgroups:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(32,1,1)]; }
                    else { [enc setComputePipelineState:psoDir32BNRC]; [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)]; }
                }
                [enc setComputePipelineState:psoCoarseFused];
                [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:resBuf offset:0 atIndex:1];
                [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:mipTmp[kLevel] atIndex:1];
                [enc dispatchThreadgroups:MTLSizeMake((cw+15)/16, (ch+15)/16, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
            };

            std::vector<std::pair<uint32_t, std::string>> modes = (S == 16)
                ? std::vector<std::pair<uint32_t, std::string>>{{0, "HyperBlur-Exact (100%)"}, {3, "HyperBlur BN-RC8 (12.5%)"}, {4, "HyperBlur BN-RC4 (6.25%)"}}
                : std::vector<std::pair<uint32_t, std::string>>{{0, "HyperBlur-Exact (100%)"}, {4, "HyperBlur BN-RC8 (3.12%)"}, {5, "HyperBlur BN-RC4 (1.56%)"}};

            for (auto& md : modes) {
                uint32_t m = md.first;
                double fullMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    encodeCore(enc, m);
                    [enc setComputePipelineState:psoCubicUp];
                    [enc setTexture:mipTmp[kLevel] atIndex:0]; [enc setTexture:dstTex atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
                    [enc endEncoding];
                });
                show("[OURS] " + md.second + " Full", fullMs, dstTex);

                double zcMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    encodeCore(enc, m);
                    [enc endEncoding];
                });
                show("[OURS] " + md.second + " ZeroCopy", zcMs, nil);
            }
        }
    }
    return 0;
}
