#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <ImageIO/ImageIO.h>
#include <vector>
#include <random>
#include <numeric>
#include <fstream>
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

std::vector<Float2> makeBilinearGaussian(float sigma, int& outPairs, bool match=false) {
    int R = 0;
    if (sigma < 0.15f) {
        outPairs = 0;
        return {{1.0f, 0.0f}};
    }
    auto w = makeDiscreteGaussian(sigma, R);
    if (match) {
        // Joint phase/variance constraints. See HyperBlurMath.residualWeights.
        double mass[4]={}, mu[4]={}, second=0, spread=0;
        std::vector<double> delta(R+1);
        for (int i=-R;i<=R;++i) {
            int r=(i%4+4)%4;
            mass[r]+=w[abs(i)];
            mu[r]+=w[abs(i)]*i*i;
        }
        for (int i=0;i<=R;++i) {
            w[i]/=4*mass[i%4];
            delta[i]=i*i-mu[i%4]/mass[i%4];
            const double both=(i?2:1)*w[i];
            second+=both*i*i;
            spread+=both*delta[i]*delta[i];
        }
        for (int i=0;i<=R;++i) {
            w[i]*=1+(sigma*sigma-second)/spread*delta[i];
            if (!(w[i]>0)) abort();
        }
    }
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

void copyPrivateToShared(id<MTLCommandQueue> queue, id<MTLTexture> privTex, id<MTLTexture> sharedTex) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromTexture:privTex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(privTex.width, privTex.height, 1)
                toTexture:sharedTex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
    [blit endEncoding]; [cb commit]; [cb waitUntilCompleted];
}

#ifndef HYPERBLUR_RENDER_LIBRARY
int main(int argc, char **argv) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        NSError* err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@"shaders.metallib"] error:&err];
        auto makePipe = [&](const char* name) -> id<MTLComputePipelineState> {
            NSError *error = nil;
            auto pipe = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:[NSString stringWithUTF8String:name]] error:&error];
            if (!pipe) { NSLog(@"Cannot load %s %@",name,error); exit(2); }
            return pipe;
        };

        id<MTLComputePipelineState> psoGen = makePipe("generate_test_image");
        id<MTLComputePipelineState> psoCopy = makePipe("compute_copy");
        id<MTLComputePipelineState> psoRefH = makePipe("ref_gaussian_h");
        id<MTLComputePipelineState> psoRefV = makePipe("ref_gaussian_v");
        id<MTLComputePipelineState> psoBoxDown = makePipe("box_down_2x");
        id<MTLComputePipelineState> psoCubicUp = makePipe("cubic_bspline_upsample");
        id<MTLComputePipelineState> psoDir16Simd = makePipe("hyperblur_direct_down_16x_simd");
        auto psoGuarded = makePipe("cubic_guarded32");
        auto psoCoverage = makePipe("coverage32");
        id<MTLComputePipelineState> psoDir32Simd = makePipe("hyperblur_direct_down_32x_simd");
        id<MTLComputePipelineState> psoDir32BNRC = makePipe("hyperblur_direct_down_32x_bnrc");
        id<MTLComputePipelineState> psoCoarseFused = makePipe("coarse_fused_residual_gaussian");

        id<MTLCommandQueue> queue = [dev newCommandQueue];
        const bool stripes = argc > 1 && std::string(argv[1]) == "--stripes";
        const bool photos = argc > 1 && std::string(argv[1]) == "--photos";
        const uint32_t W = stripes ? 1024 : 3840, H = stripes ? 1024 : 2160;
        const auto group = MTLSizeMake(16,16,1);
        const auto full = MTLSizeMake(W,H,1);
        constexpr float sigma = 64;
        auto finish = [](id<MTLCommandBuffer> cb) {
            [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted) { NSLog(@"%@",cb.error); exit(3); }
        };
        auto dstTex = makeTex(dev,W,H,MTLPixelFormatRGBA8Unorm);
        auto readback = makeTex(dev,W,H,MTLPixelFormatRGBA8Unorm,true);
        auto tmpF32 = makeTex(dev,W,H,MTLPixelFormatRGBA32Float);
        auto refF32 = makeTex(dev,W,H,MTLPixelFormatRGBA32Float,true);
        id<MTLTexture> mip[6], field[6], source[4];
        for (int i=1; i<=5; ++i) {
            const uint32_t w=(W+(1<<i)-1)>>i, h=(H+(1<<i)-1)>>i;
            mip[i]=makeTex(dev,w,h,MTLPixelFormatRGBA8Unorm);
            field[i]=makeTex(dev,w,h,MTLPixelFormatRGBA8Unorm);
        }
        auto borderIn=makeTex(dev,mip[5].width+4,mip[5].height+4,MTLPixelFormatRGBA8Unorm);
        auto borderOut=makeTex(dev,mip[5].width+4,mip[5].height+4,MTLPixelFormatRGBA8Unorm);
        for (auto &src:source) src=makeTex(dev,W,H,MTLPixelFormatRGBA8Unorm,photos);
        auto generate = [&](int frame, uint32_t kind, uint32_t phase){
            BlurParams p = {W,H,W,H,0,0,0,1,1,float(frame*9),float(frame*5),phase,kind};
            auto cb=[queue commandBuffer]; auto e=[cb computeCommandEncoder];
            [e setComputePipelineState:psoGen]; [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setTexture:source[frame] atIndex:0]; [e dispatchThreads:full threadsPerThreadgroup:group];
            [e endEncoding]; finish(cb);
        };
        MPSImageGaussianBlur *mps = [[MPSImageGaussianBlur alloc] initWithDevice:dev sigma:sigma];
        mps.edgeMode = MPSImageEdgeModeClamp;
        int radius;
        auto refWeights=makeDiscreteGaussian(sigma,radius);
        std::vector<Float2> weights[6];
        int pairs[6];
        for(int k: {4,5}) {
            const double s=1<<k;
            weights[k]=makeBilinearGaussian(sqrt(sigma*sigma/(s*s)-5./12+1./(12*s*s)),pairs[k]);
        }
        int mp;
        auto matched = makeBilinearGaussian(sqrt(4.-5./12+1./(12*32*32)),mp,true);
        if (mp!=pairs[5]) abort();
        // The first four methods differ only in the placement of 16 samples.
        enum Method { COVERAGE, IGN_PHASE, REVERSE, GRID, DENSE, BOX, RING4, RING8,
                      DENSE16, BOX16, MATCHED, GUARDED, G_IGN, G_REV, G_GRID, G_DENSE, G_RING4, G_RING8, MPS, COPY, BLIT, COUNT };
        const char* names[]={"coverage","ign_phase","bit_reverse","grid16","dense","box_chain",
                             "ring4","ring8","dense_s16","box_s16","matched","guarded","guard_ign","guard_reverse",
                             "guard_grid","guard_dense","guard_ring4","guard_ring8","mps","compute_copy","blit"};
        auto run=[&](int method,int frame,bool reconstruct) {
            auto src=source[frame]; auto cb=[queue commandBuffer];
            if (method==MPS) {
                [mps encodeToCommandBuffer:cb sourceTexture:src destinationTexture:dstTex];
            } else if (method==BLIT) {
                auto blit=[cb blitCommandEncoder];
                [blit copyFromTexture:src toTexture:dstTex]; [blit endEncoding];
            } else {
                auto e=[cb computeCommandEncoder];
                auto dispatch=[&](id<MTLComputePipelineState> pipe,id<MTLTexture> in,id<MTLTexture> out){
                    [e setComputePipelineState:pipe]; [e setTexture:in atIndex:0]; [e setTexture:out atIndex:1];
                    [e dispatchThreads:MTLSizeMake(out.width,out.height,1) threadsPerThreadgroup:group];
                };
                if(method==COPY) dispatch(psoCopy,src,dstTex);
                else {
                    int k=(method==DENSE16 || method==BOX16)?4:5;
                    const bool guard=method>=GUARDED;
                    const int variants[]={COVERAGE,IGN_PHASE,REVERSE,GRID,DENSE,RING4,RING8};
                    int reducer=guard?variants[method-GUARDED]:method==MATCHED?COVERAGE:method;
                    auto reduced=guard?borderIn:mip[k];
                    auto filtered=guard?borderOut:field[k];
                    uint32_t cw=reduced.width, ch=reduced.height;
                    BlurParams p={W,H,cw,ch,sigma,0,pairs[k],1<<k,guard?-2.f:0.f,0,0,0,
                         uint32_t(reducer==RING8?4:reducer==RING4?5:reducer)};
                    [e setBytes:&p length:sizeof(p) atIndex:0];
                    if (reducer==DENSE || reducer==DENSE16) {
                        [e setComputePipelineState:k==4?psoDir16Simd:psoDir32Simd];
                        [e setTexture:src atIndex:0]; [e setTexture:reduced atIndex:1];
                        [e dispatchThreadgroups:MTLSizeMake(k==4?(cw+1)/2:cw,ch,1) threadsPerThreadgroup:MTLSizeMake(32,1,1)];
                    } else if (method==BOX || method==BOX16) {
                        for(int i=1;i<=k;i++) dispatch(psoBoxDown,i==1?src:mip[i-1],mip[i]);
                    } else dispatch(reducer<=GRID?psoCoverage:psoDir32BNRC,src,reduced);
                    [e setComputePipelineState:psoCoarseFused];
                    const auto &coeffs=method>=MATCHED?matched:weights[k];
                    [e setBytes:coeffs.data() length:coeffs.size()*sizeof(Float2) atIndex:1];
                    [e setTexture:reduced atIndex:0]; [e setTexture:filtered atIndex:1];
                    [e dispatchThreadgroups:MTLSizeMake((cw+15)/16,(ch+15)/16,1) threadsPerThreadgroup:group];
                    if(reconstruct) dispatch(guard?psoGuarded:psoCubicUp,filtered,dstTex);
                }
                [e endEncoding];
            }
            finish(cb);
            return (cb.GPUEndTime-cb.GPUStartTime)*1000;
        };
        auto pixels=[&](int method,int frame) {
            run(method,frame,true);
            copyPrivateToShared(queue,dstTex,readback);
            return readTextureRGBA8(readback);
        };
        if (stripes) {
            std::cout << "direction,phase,method,mean_red,min_red,max_red\n";
            for(unsigned kind=1;kind<=5;++kind) for(unsigned offset=0;offset<(kind==5?1:32);offset++) @autoreleasepool {
                generate(0,kind,offset);
                for(int method=0;method<=MPS;method++) {
                    const auto rgb=pixels(method,0);
                    double sum=0,lo=255,hi=0; int n=0;
                    for(unsigned y=256;y<H-256;y++) for(unsigned x=256;x<W-256;x++) {
                        double red=255.0*rgb[(y*W+x)*3];
                        sum+=red; ++n; lo=std::min(lo,red); hi=std::max(hi,red);
                    }
                    std::cout << kind << "," << offset << "," << names[method] << "," << sum/n << "," << lo << "," << hi << "\n";
                }
            }
            return 0;
        }
        std::cout << "device " << dev.name.UTF8String << " 4K RGBA8 sigma 64\n";
        if (photos) {
            NSString *files[] = {@"tokyo_neon.jpg", @"alpine_golden.jpg"};
            for (int f=0; f<2; ++f) {
                NSString *path=[@"../../apps/flutter_demo/assets/images/" stringByAppendingString:files[f]];
                auto url=[NSURL fileURLWithPath:path];
                auto imgSrc=CGImageSourceCreateWithURL((__bridge CFURLRef)url,nullptr);
                if (!imgSrc) { NSLog(@"Missing %@",path); return 1; }
                auto img=CGImageSourceCreateImageAtIndex(imgSrc,0,nullptr);
                auto cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                std::vector<uint8_t> bytes(W*H*4);
                auto ctx=CGBitmapContextCreate(bytes.data(),W,H,8,W*4,cs,kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
                CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
                CGContextDrawImage(ctx,CGRectMake(0,0,W,H),img);
                [source[f] replaceRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0 withBytes:bytes.data() bytesPerRow:W*4];
                std::cout << "photo " << f << " " << files[f].UTF8String << " " << CGImageGetWidth(img) << " " << CGImageGetHeight(img) << "\n";
                CGContextRelease(ctx); CGImageRelease(img); CGColorSpaceRelease(cs); CFRelease(imgSrc);
            }
        } else {
        for(int f=0;f<4;f++) generate(f,0,0);
        std::vector<int> order;
        std::vector<double> samples[2*COUNT];
        for(int m=0;m<COUNT;m++){
            order.push_back(m);
            if(m<MPS) order.push_back(m+COUNT);
        }
        std::mt19937 rng(1009);
        for(int iter=-12;iter<60;iter++) @autoreleasepool {
            std::shuffle(order.begin(),order.end(),rng);
            for(int i:order) {
                const double ms=run(i%COUNT,(iter+12)%4,i<COUNT);
                if(iter>=0) samples[i].push_back(ms);
            }
        }
        std::cout << std::fixed << std::setprecision(6);
        std::sort(order.begin(),order.end());
        for(int i:order) {
            const char *kind=i<COUNT?"full":"prepass";
            auto &v=samples[i];
            std::cout<<"samples_ms "<<names[i%COUNT]<<" "<<kind;
            for(double t:v) std::cout<<" "<<t;
            std::sort(v.begin(),v.end());
            std::cout<<"\ntiming_ms "<<names[i%COUNT]<<" "<<kind<<" median "<<(v[29]+v[30])/2<<" p95 "<<v[56]<<"\n";
        }
        }
        for(int frame=0;frame<(photos?2:4);frame++) @autoreleasepool {
            auto cb=[queue commandBuffer]; auto e=[cb computeCommandEncoder];
            BlurParams p={W,H,W,H,sigma,0,radius,1,0,0,0,0,0};
            [e setBytes:&p length:sizeof(p) atIndex:0];
            [e setBytes:refWeights.data() length:refWeights.size()*sizeof(float) atIndex:1];
            [e setComputePipelineState:psoRefH]; [e setTexture:source[frame] atIndex:0]; [e setTexture:tmpF32 atIndex:1];
            [e dispatchThreads:full threadsPerThreadgroup:group];
            [e setComputePipelineState:psoRefV]; [e setTexture:tmpF32 atIndex:0]; [e setTexture:refF32 atIndex:1];
            [e dispatchThreads:full threadsPerThreadgroup:group]; [e endEncoding]; finish(cb);
            auto reference=readTextureRGBA32F(refF32);
            for(int m=0;m<=MPS;m++) {
                auto q=computeMetrics(reference,pixels(m,frame),W,H,0);
                std::cout << "psnr " << names[m] << " " << frame << " " << q.psnr << " max_error " << q.maxErr << "\n";
            }
        }
        std::cout << "BENCH_COMPLETE\n";
    }
    return 0;
}
#endif
