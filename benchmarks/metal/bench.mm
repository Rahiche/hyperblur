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

// 32x48 banded FP16 Toeplitz Gaussian matrix for 32x32 output tile (halo = 8)
std::vector<uint16_t> makeGaussianMatrix32x48(float sigma) {
    int R = 8;
    std::vector<double> w(2 * R + 1);
    double sum = 0.0;
    for (int i = -R; i <= R; ++i) {
        w[i + R] = std::exp(-0.5 * double(i * i) / (double(sigma) * double(sigma)));
        sum += w[i + R];
    }
    for (auto& v : w) v /= sum;

    std::vector<uint16_t> mat(32 * 48, 0);
    for (int r = 0; r < 32; ++r) {
        for (int k = -R; k <= R; ++k) {
            int c = r + 8 + k;
            if (c >= 0 && c < 48) {
                __fp16 hv = (__fp16)w[k + R];
                uint16_t bits;
                memcpy(&bits, &hv, 2);
                mat[r * 48 + c] = bits;
            }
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
        out[i * 3 + 0] = raw[i * 4 + 0] / 255.0f;
        out[i * 3 + 1] = raw[i * 4 + 1] / 255.0f;
        out[i * 3 + 2] = raw[i * 4 + 2] / 255.0f;
    }
    return out;
}

std::vector<float> readTextureRGBA32F(id<MTLTexture> tex) {
    size_t w = tex.width, h = tex.height;
    std::vector<float> raw(w * h * 4);
    [tex getBytes:raw.data() bytesPerRow:w * 16 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    std::vector<float> out(w * h * 3);
    for (size_t i = 0; i < w * h; ++i) {
        out[i * 3 + 0] = std::clamp(raw[i * 4 + 0], 0.0f, 1.0f);
        out[i * 3 + 1] = std::clamp(raw[i * 4 + 1], 0.0f, 1.0f);
        out[i * 3 + 2] = std::clamp(raw[i * 4 + 2], 0.0f, 1.0f);
    }
    return out;
}

QualityMetrics computeMetrics(const std::vector<float>& ref, const std::vector<float>& test, int w, int h, int margin) {
    double mse = 0.0, maxE = 0.0;
    size_t count = 0;
    for (int y = margin; y < h - margin; ++y) {
        for (int x = margin; x < w - margin; ++x) {
            size_t idx = (size_t(y) * w + x) * 3;
            for (int c = 0; c < 3; ++c) {
                double d = std::abs(double(ref[idx + c]) - double(test[idx + c]));
                mse += d * d;
                if (d > maxE) maxE = d;
                count++;
            }
        }
    }
    mse /= double(count);
    double psnr = (mse < 1e-12) ? 99.9 : 10.0 * std::log10(1.0 / mse);

    const double C1 = 0.01 * 0.01, C2 = 0.03 * 0.03;
    double ssimSum = 0.0;
    int ssimBlocks = 0;
    for (int y = margin; y < h - margin - 8; y += 8) {
        for (int x = margin; x < w - margin - 8; x += 8) {
            double mx = 0, my = 0;
            double xvals[64], yvals[64];
            int k = 0;
            for (int dy = 0; dy < 8; ++dy) {
                for (int dx = 0; dx < 8; ++dx) {
                    size_t idx = (size_t(y + dy) * w + (x + dx)) * 3;
                    double lx = 0.2126 * ref[idx] + 0.7152 * ref[idx + 1] + 0.0722 * ref[idx + 2];
                    double ly = 0.2126 * test[idx] + 0.7152 * test[idx + 1] + 0.0722 * test[idx + 2];
                    xvals[k] = lx; yvals[k] = ly;
                    mx += lx; my += ly;
                    k++;
                }
            }
            mx /= 64.0; my /= 64.0;
            double vx = 0, vy = 0, cov = 0;
            for (int i = 0; i < 64; ++i) {
                double dxv = xvals[i] - mx, dyv = yvals[i] - my;
                vx += dxv * dxv; vy += dyv * dyv; cov += dxv * dyv;
            }
            vx /= 63.0; vy /= 63.0; cov /= 63.0;
            ssimSum += ((2 * mx * my + C1) * (2 * cov + C2)) / ((mx * mx + my * my + C1) * (vx + vy + C2));
            ssimBlocks++;
        }
    }
    return {psnr, ssimSum / double(ssimBlocks), maxE};
}

id<MTLTexture> makeTex(id<MTLDevice> dev, uint32_t w, uint32_t h, MTLPixelFormat fmt, bool shared = false, bool mipmapped = false) {
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:mipmapped];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    d.storageMode = shared ? MTLStorageModeShared : MTLStorageModePrivate;
    return [dev newTextureWithDescriptor:d];
}

double benchmarkGPU(id<MTLCommandQueue> queue, int warmup, int iters, void (^encodeBlock)(id<MTLCommandBuffer>)) {
    for (int i = 0; i < warmup; ++i) {
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            encodeBlock(cb);
            [cb commit];
            [cb waitUntilCompleted];
        }
    }
    std::vector<double> times;
    times.reserve(iters);
    for (int i = 0; i < iters; ++i) {
        @autoreleasepool {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            encodeBlock(cb);
            [cb commit];
            [cb waitUntilCompleted];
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
    [blit endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
}

int main() {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        std::cout << "==================================================================================================\n";
        std::cout << "  HYPERBLUR ROUND 3 — BN-RC Blue-Noise Sub-Nyquist + SRAM B-Spline + 32x32 Matrix v3\n";
        std::cout << "  GPU: " << [dev.name UTF8String] << " | Apple9 (M3+): " << ([dev supportsFamily:MTLGPUFamilyApple9] ? "YES" : "NO") << "\n";
        std::cout << "==================================================================================================\n";

        NSError* err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@"shaders.metallib"] error:&err];
        if (!lib) { std::cerr << "Metallib error\n"; return 1; }

        auto makePipe = [&](const char* name) -> id<MTLComputePipelineState> {
            id<MTLFunction> fn = [lib newFunctionWithName:[NSString stringWithUTF8String:name]];
            if (!fn) { std::cerr << "Missing kernel: " << name << "\n"; exit(1); }
            NSError* e = nil;
            id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:fn error:&e];
            if (!pso) { std::cerr << "PSO error " << name << ": " << [[e localizedDescription] UTF8String] << "\n"; exit(1); }
            return pso;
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
        id<MTLComputePipelineState> psoCubicUpSRAM = makePipe("cubic_bspline_upsample_sram");
        id<MTLComputePipelineState> psoMatrixV3 = makePipe("hyperblur_simdgroup_matrix_v3");
        id<MTLComputePipelineState> psoDir16Simd = makePipe("hyperblur_direct_down_16x_simd");
        id<MTLComputePipelineState> psoDir16BNRC = makePipe("hyperblur_direct_down_16x_bnrc");
        id<MTLComputePipelineState> psoDir32Simd = makePipe("hyperblur_direct_down_32x_simd");
        id<MTLComputePipelineState> psoDir32BNRC = makePipe("hyperblur_direct_down_32x_bnrc");
        id<MTLComputePipelineState> psoCoarseFused = makePipe("coarse_fused_residual_gaussian");

        id<MTLCommandQueue> queue = [dev newCommandQueue];
        const uint32_t W = 3840, H = 2160;
        const double imageMB = double(W) * double(H) * 4.0 / (1024.0 * 1024.0);

        id<MTLTexture> srcTex = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> mipmappedSrc = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, false, true);
        id<MTLTexture> dstTex = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm);
        id<MTLTexture> sharedReadback = makeTex(dev, W, H, MTLPixelFormatRGBA8Unorm, true);

        id<MTLTexture> srcF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> tmpF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> refF32 = makeTex(dev, W, H, MTLPixelFormatRGBA32Float);
        id<MTLTexture> refReadback = makeTex(dev, W, H, MTLPixelFormatRGBA32Float, true);

        NSMutableArray<id<MTLTexture>>* mip = [NSMutableArray arrayWithCapacity:6];
        NSMutableArray<id<MTLTexture>>* mipTmp = [NSMutableArray arrayWithCapacity:6];
        for (int i = 0; i < 6; ++i) {
            uint32_t mw = std::max(1u, ((W + (1u<<i)-1)>>i));
            uint32_t mh = std::max(1u, ((H + (1u<<i)-1)>>i));
            [mip addObject:(i == 0) ? srcTex : makeTex(dev, mw, mh, MTLPixelFormatRGBA8Unorm)];
            [mipTmp addObject:makeTex(dev, mw, mh, MTLPixelFormatRGBA8Unorm)];
        }

        auto generateScene = [&](float sx, float sy) {
            BlurParams p = {W, H, W, H, 0, 0, 0, 1, 1.0f, sx, sy, 0, 0};
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoGen];
            [enc setBytes:&p length:sizeof(p) atIndex:0];
            [enc setTexture:srcTex atIndex:0];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc setTexture:mipmappedSrc atIndex:0];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc setTexture:srcF32 atIndex:0];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding];
            [cb commit]; [cb waitUntilCompleted];
        };
        generateScene(0.0f, 0.0f);

        double compCopyMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoCopy];
            [enc setTexture:srcTex atIndex:0]; [enc setTexture:dstTex atIndex:1];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding];
        });
        double genMipMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            [blit generateMipmapsForTexture:mipmappedSrc];
            [blit endEncoding];
        });
        double upsampleTMUMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoCubicUp];
            [enc setTexture:mip[4] atIndex:0]; [enc setTexture:dstTex atIndex:1];
            [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding];
        });
        double upsampleSRAMMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
            BlurParams p = {W, H, ((W + (1u<<4)-1)>>4), ((H + (1u<<4)-1)>>4), 32.0f, 0, 0, 16, 1.0f, 0, 0, 0, 0};
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:psoCubicUpSRAM];
            [enc setBytes:&p length:sizeof(p) atIndex:0];
            [enc setTexture:mip[4] atIndex:0]; [enc setTexture:dstTex atIndex:1];
            [enc dispatchThreadgroups:MTLSizeMake((W + 15) / 16, (H + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc endEncoding];
        });

        std::cout << "=== MICRO-BENCHMARKS (4K 3840x2160) ===\n";
        std::cout << "  Compute Copy (R+W = 63.3 MB):             " << std::fixed << std::setprecision(4) << compCopyMs
                  << " ms (" << std::setprecision(1) << (imageMB * 2.0 / compCopyMs) << " GB/s)\n";
        std::cout << "  Apple Blit generateMipmaps (all mips):    " << std::setprecision(4) << genMipMs << " ms\n";
        std::cout << "  4-Tap Cubic B-Spline Upsample (TMU):      " << upsampleTMUMs << " ms\n";
        std::cout << "  [OURS] SRAM-Cached Cubic B-Spline (64x):  " << upsampleSRAMMs << " ms  ("
                  << std::setprecision(2) << (upsampleTMUMs / upsampleSRAMMs) << "x faster upsample!)\n\n";

        std::vector<float> testSigmas = {3.0f, 32.0f, 64.0f};
        for (float sigma : testSigmas) {
            std::cout << "==================================================================================================\n";
            std::cout << "  BLUR RADIUS: sigma = " << std::setprecision(1) << sigma << " px (4K 3840x2160)\n";
            std::cout << "==================================================================================================\n";
            std::cout << std::left << std::setw(40) << "Algorithm"
                      << std::right << std::setw(9) << "GPU(ms)"
                      << std::setw(8) << "vs MPS"
                      << std::setw(9) << "vs Kaw."
                      << std::setw(9) << "vs Copy"
                      << std::setw(9) << "PSNR"
                      << std::setw(8) << "SSIM"
                      << std::setw(8) << "MaxErr\n";
            std::cout << std::string(100, '-') << "\n";

            int refR = 0;
            auto refW = makeDiscreteGaussian(sigma, refR);
            id<MTLBuffer> refWBuf = [dev newBufferWithBytes:refW.data() length:refW.size() * sizeof(float) options:MTLResourceStorageModeShared];
            {
                BlurParams p = {W, H, W, H, sigma, 0, refR, 1, 1.0f, 0, 0, 0, 0};
                id<MTLCommandBuffer> cb = [queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:refWBuf offset:0 atIndex:1];
                [enc setComputePipelineState:psoRefH]; [enc setTexture:srcF32 atIndex:0]; [enc setTexture:tmpF32 atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc setComputePipelineState:psoRefV]; [enc setTexture:tmpF32 atIndex:0]; [enc setTexture:refF32 atIndex:1];
                [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            }
            copyPrivateToShared(queue, refF32, refReadback);
            auto refImg = readTextureRGBA32F(refReadback);
            int margin = std::min(128, (int)std::ceil(sigma * 2.5f));

            MPSImageGaussianBlur* mpsBlur = [[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:sigma];
            mpsBlur.edgeMode = MPSImageEdgeModeClamp;
            double mpsMs = benchmarkGPU(queue, 20, 120, ^(id<MTLCommandBuffer> cb) {
                [mpsBlur encodeToCommandBuffer:cb sourceTexture:srcTex destinationTexture:dstTex];
            });

            int kawK = (sigma <= 4.0f) ? 1 : (sigma <= 36.0f) ? 4 : 5;
            float kawOff = (sigma <= 4.0f) ? 1.0f : (sigma <= 36.0f) ? 1.75f : 2.1f;
            double kawMs = benchmarkGPU(queue, 20, 120, ^(id<MTLCommandBuffer> cb) {
                BlurParams p = {W, H, W, H, sigma, 0, 0, 1, kawOff, 0, 0, 0, 0};
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0];
                [enc setComputePipelineState:psoKawDown];
                for (int i = 0; i < kawK; ++i) {
                    [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i + 1] atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(mip[i + 1].width, mip[i + 1].height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                }
                [enc setComputePipelineState:psoKawUp];
                for (int i = kawK; i >= 1; --i) {
                    id<MTLTexture> inT = (i == kawK) ? mip[i] : mipTmp[i];
                    id<MTLTexture> outT = (i == 1) ? dstTex : mipTmp[i - 1];
                    [enc setTexture:inT atIndex:0]; [enc setTexture:outT atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(outT.width, outT.height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                }
                [enc endEncoding];
            });

            auto printRow = [&](const std::string& name, double ms, id<MTLTexture> evalTex, bool hasMetrics = true) {
                std::cout << std::left << std::setw(40) << name
                          << std::right << std::setw(9) << std::setprecision(4) << ms;
                if (!hasMetrics) {
                    std::cout << "   field only, excludes reconstruction\n";
                    return;
                }
                std::cout << std::setw(7) << std::setprecision(2) << (mpsMs / ms) << "x"
                          << std::setw(8) << std::setprecision(2) << (kawMs / ms) << "x"
                          << std::setw(8) << std::setprecision(2) << (compCopyMs / ms) << "x";
                if (hasMetrics && evalTex) {
                    copyPrivateToShared(queue, evalTex, sharedReadback);
                    auto m = computeMetrics(refImg, readTextureRGBA8(sharedReadback), W, H, margin);
                    std::cout << std::setw(9) << std::setprecision(2) << m.psnr
                              << std::setw(8) << std::setprecision(4) << m.ssim
                              << std::setw(8) << std::setprecision(4) << m.maxErr << "\n";
                } else {
                    std::cout << std::setw(9) << "n/a" << std::setw(8) << "n/a" << std::setw(8) << "n/a\n";
                }
            };

            { id<MTLCommandBuffer> cb = [queue commandBuffer]; [mpsBlur encodeToCommandBuffer:cb sourceTexture:srcTex destinationTexture:dstTex]; [cb commit]; [cb waitUntilCompleted]; }
            printRow("Apple MPSImageGaussianBlur", mpsMs, dstTex);
            {
                BlurParams p = {W, H, W, H, sigma, 0, 0, 1, kawOff, 0, 0, 0, 0};
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setComputePipelineState:psoKawDown];
                for (int i = 0; i < kawK; ++i) { [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i + 1] atIndex:1]; [enc dispatchThreads:MTLSizeMake(mip[i + 1].width, mip[i + 1].height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)]; }
                [enc setComputePipelineState:psoKawUp];
                for (int i = kawK; i >= 1; --i) { id<MTLTexture> inT = (i == kawK) ? mip[i] : mipTmp[i]; id<MTLTexture> outT = (i == 1) ? dstTex : mipTmp[i - 1]; [enc setTexture:inT atIndex:0]; [enc setTexture:outT atIndex:1]; [enc dispatchThreads:MTLSizeMake(outT.width, outT.height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)]; }
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            }
            printRow("Dual Kawase (SIGGRAPH 2015)", kawMs, dstTex);

            if (sigma <= 5.0f) {
                auto mat32 = makeGaussianMatrix32x48(sigma);
                id<MTLBuffer> matBuf = [dev newBufferWithBytes:mat32.data() length:mat32.size() * 2 options:MTLResourceStorageModeShared];
                double matV3Ms = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                    BlurParams p = {W, H, W, H, sigma, 0, 8, 1, 1.0f, 0, 0, 0, 0};
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    [enc setComputePipelineState:psoMatrixV3];
                    [enc setBuffer:matBuf offset:0 atIndex:0];
                    [enc setBytes:&p length:sizeof(p) atIndex:1];
                    [enc setTexture:srcTex atIndex:0];
                    [enc setTexture:dstTex atIndex:1];
                    [enc dispatchThreadgroups:MTLSizeMake((W + 31) / 32, (H + 31) / 32, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    [enc endEncoding];
                });
                printRow("[OURS] HyperBlur-Matrix v3 (32x32 MMA)", matV3Ms, dstTex);
            } else {
                int kLevel = (sigma <= 40.0f) ? 4 : 5;
                int S = 1 << kLevel;
                uint32_t cw = ((W + (1u<<kLevel)-1)>>kLevel), ch = ((H + (1u<<kLevel)-1)>>kLevel);
                double varRem = (double(sigma) * double(sigma) - (double(S * S - 1) / 12.0) - (double(S * S) / 3.0)) / double(S * S);
                float resSigma = (varRem > 0.01) ? (float)std::sqrt(varRem) : 0.0f;
                int resPairs = 0;
                auto resTaps = makeBilinearGaussian(resSigma, resPairs);
                id<MTLBuffer> resBuf = [dev newBufferWithBytes:resTaps.data() length:resTaps.size() * sizeof(Float2) options:MTLResourceStorageModeShared];

                // Box chain
                double smolMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    [enc setComputePipelineState:psoBoxDown];
                    for (int i = 0; i < kLevel; ++i) {
                        [enc setTexture:mip[i] atIndex:0]; [enc setTexture:mip[i + 1] atIndex:1];
                        [enc dispatchThreads:MTLSizeMake(mip[i + 1].width, mip[i + 1].height, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    }
                    BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, 0};
                    [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:resBuf offset:0 atIndex:1];
                    [enc setComputePipelineState:psoBilinH]; [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:mipTmp[kLevel] atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    [enc setComputePipelineState:psoBilinV]; [enc setTexture:mipTmp[kLevel] atIndex:0]; [enc setTexture:mip[kLevel] atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    [enc setComputePipelineState:psoCubicUp]; [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:dstTex atIndex:1];
                    [enc dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    [enc endEncoding];
                });
                printRow("Local box chain", smolMs, dstTex);

                auto encodeCore = ^(id<MTLComputeCommandEncoder> enc, uint32_t sparseMode) {
                    BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, sparseMode};
                    [enc setBytes:&p length:sizeof(p) atIndex:0];
                    [enc setTexture:srcTex atIndex:0]; [enc setTexture:mip[kLevel] atIndex:1];
                    if (S == 16) {
                        if (sparseMode == 0) {
                            [enc setComputePipelineState:psoDir16Simd];
                            [enc dispatchThreadgroups:MTLSizeMake((cw + 1) / 2, ch, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                        } else {
                            [enc setComputePipelineState:psoDir16BNRC];
                            [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                        }
                    } else {
                        if (sparseMode == 0) {
                            [enc setComputePipelineState:psoDir32Simd];
                            [enc dispatchThreadgroups:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                        } else {
                            [enc setComputePipelineState:psoDir32BNRC];
                            [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                        }
                    }
                    [enc setComputePipelineState:psoCoarseFused];
                    [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:resBuf offset:0 atIndex:1];
                    [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:mipTmp[kLevel] atIndex:1];
                    [enc dispatchThreadgroups:MTLSizeMake((cw + 15) / 16, (ch + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                };

                struct Variant { uint32_t mode; std::string lblFull; std::string lblZC; };
                std::vector<Variant> vars = (S == 16)
                    ? std::vector<Variant>{
                        {0, "[OURS] Direct-100% + SRAM-BSpline", "[OURS] ZeroCopy-100% Exact"},
                        {3, "[OURS] BN-RC8 12.5% + SRAM-BSpline", "[OURS] ZeroCopy BN-RC8 (12.5%)"},
                        {4, "[OURS] BN-RC4 6.25% + SRAM-BSpline", "[OURS] ZeroCopy BN-RC4 (6.25%)"},
                        {5, "[OURS] BN-RC2 3.12% + SRAM-BSpline", "[OURS] ZeroCopy BN-RC2 (3.12%)"},
                      }
                    : std::vector<Variant>{
                        {0, "[OURS] Direct-100% 32x + SRAM-BSpline", "[OURS] ZeroCopy-100% (32x)"},
                        {4, "[OURS] BN-RC8 3.12% + SRAM-BSpline", "[OURS] ZeroCopy BN-RC8 (3.12%)"},
                        {5, "[OURS] BN-RC4 1.56% + SRAM-BSpline", "[OURS] ZeroCopy BN-RC4 (1.56%)"},
                      };

                for (auto& v : vars) {
                    uint32_t m = v.mode;
                    double fullMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                        encodeCore(enc, m);
                        BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, m};
                        [enc setComputePipelineState:psoCubicUpSRAM];
                        [enc setBytes:&p length:sizeof(p) atIndex:0];
                        [enc setTexture:mipTmp[kLevel] atIndex:0]; [enc setTexture:dstTex atIndex:1];
                        [enc dispatchThreadgroups:MTLSizeMake((W + 15) / 16, (H + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                        [enc endEncoding];
                    });
                    printRow(v.lblFull, fullMs, dstTex, true);

                    double zcMs = benchmarkGPU(queue, 30, 150, ^(id<MTLCommandBuffer> cb) {
                        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                        encodeCore(enc, m);
                        [enc endEncoding];
                    });
                    printRow(v.lblZC, zcMs, nil, false);
                }
            }
            std::cout << "\n";
        }

        // ====================================================================
        // TEMPORAL SCROLL STABILITY TEST FOR BN-RC (sigma = 32 px, 8 frames!)
        // ====================================================================
        std::cout << "==================================================================================================\n";
        std::cout << "  TEMPORAL SCROLL STABILITY — BN-RC Blue-Noise Centrosymmetric (sigma=32, 1px/frame x 8 frames)\n";
        std::cout << "==================================================================================================\n";
        {
            float sigma = 32.0f;
            int kLevel = 4, S = 16;
            uint32_t cw = ((W + (1u<<kLevel)-1)>>kLevel), ch = ((H + (1u<<kLevel)-1)>>kLevel);
            double varRem = (double(sigma) * double(sigma) - (double(S * S - 1) / 12.0) - (double(S * S) / 3.0)) / double(S * S);
            float resSigma = (float)std::sqrt(varRem);
            int resPairs = 0;
            auto resTaps = makeBilinearGaussian(resSigma, resPairs);
            id<MTLBuffer> resBuf = [dev newBufferWithBytes:resTaps.data() length:resTaps.size() * sizeof(Float2) options:MTLResourceStorageModeShared];

            int refR = 0;
            auto refW = makeDiscreteGaussian(sigma, refR);
            id<MTLBuffer> refWBuf = [dev newBufferWithBytes:refW.data() length:refW.size() * sizeof(float) options:MTLResourceStorageModeShared];

            struct Cfg { uint32_t mode; std::string name; };
            std::vector<Cfg> cfgs = {
                {0, "Direct-100% Exact"},
                {3, "BN-RC8 (12.5% Blue-Noise)"},
                {4, "BN-RC4 (6.25% Blue-Noise)"},
                {5, "BN-RC2 (3.12% Blue-Noise)"},
            };

            std::vector<double> minPsnr(cfgs.size(), 999.0), maxErr(cfgs.size(), 0.0), maxFlicker(cfgs.size(), 0.0);
            std::vector<std::vector<float>> prevErr(cfgs.size());

            for (int f = 0; f < 8; ++f) {
                generateScene(float(f), float(f));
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

                for (size_t ci = 0; ci < cfgs.size(); ++ci) {
                    uint32_t m = cfgs[ci].mode;
                    id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    BlurParams p = {W, H, cw, ch, sigma, resSigma, resPairs, S, 1.0f, 0, 0, 0, m};
                    [enc setBytes:&p length:sizeof(p) atIndex:0];
                    [enc setTexture:srcTex atIndex:0]; [enc setTexture:mip[kLevel] atIndex:1];
                    if (m == 0) {
                        [enc setComputePipelineState:psoDir16Simd];
                        [enc dispatchThreadgroups:MTLSizeMake((cw + 1) / 2, ch, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc setComputePipelineState:psoDir16BNRC];
                        [enc dispatchThreads:MTLSizeMake(cw, ch, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    }
                    [enc setComputePipelineState:psoCoarseFused];
                    [enc setBytes:&p length:sizeof(p) atIndex:0]; [enc setBuffer:resBuf offset:0 atIndex:1];
                    [enc setTexture:mip[kLevel] atIndex:0]; [enc setTexture:mipTmp[kLevel] atIndex:1];
                    [enc dispatchThreadgroups:MTLSizeMake((cw + 15) / 16, (ch + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    [enc setComputePipelineState:psoCubicUpSRAM];
                    [enc setBytes:&p length:sizeof(p) atIndex:0];
                    [enc setTexture:mipTmp[kLevel] atIndex:0]; [enc setTexture:dstTex atIndex:1];
                    [enc dispatchThreadgroups:MTLSizeMake((W + 15) / 16, (H + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];

                    copyPrivateToShared(queue, dstTex, sharedReadback);
                    auto testImg = readTextureRGBA8(sharedReadback);
                    auto q = computeMetrics(refImg, testImg, W, H, 96);
                    minPsnr[ci] = std::min(minPsnr[ci], q.psnr);
                    maxErr[ci] = std::max(maxErr[ci], q.maxErr);

                    std::vector<float> errF(W * H);
                    for (size_t i = 0; i < W * H; ++i) errF[i] = testImg[i*3+1] - refImg[i*3+1];
                    if (f > 0) {
                        double rmsD = 0.0; size_t cnt = 0;
                        for (int y = 96; y < int(H) - 96; ++y)
                            for (int x = 96; x < int(W) - 96; ++x) {
                                double d = double(errF[y * W + x]) - double(prevErr[ci][y * W + x]);
                                rmsD += d * d; cnt++;
                            }
                        maxFlicker[ci] = std::max(maxFlicker[ci], std::sqrt(rmsD / double(cnt)) * 255.0);
                    }
                    prevErr[ci] = std::move(errF);
                }
            }
            std::cout << std::left << std::setw(28) << "Method"
                      << std::right << std::setw(14) << "Worst PSNR"
                      << std::setw(14) << "Worst MaxErr"
                      << std::setw(24) << "Temporal Flicker(0..255)\n";
            std::cout << std::string(80, '-') << "\n";
            for (size_t ci = 0; ci < cfgs.size(); ++ci) {
                std::cout << std::left << std::setw(28) << cfgs[ci].name
                          << std::right << std::setw(11) << std::setprecision(2) << minPsnr[ci] << " dB"
                          << std::setw(14) << std::setprecision(4) << maxErr[ci]
                          << std::setw(20) << std::setprecision(3) << maxFlicker[ci] << " / 255\n";
            }
        }
    }
    return 0;
}
