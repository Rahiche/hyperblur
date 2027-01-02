// Native Metal research runner. Build in an isolated temporary directory.
#define HYPERBLUR_RENDER_LIBRARY
#include "../../../metal/verify_final.mm"
#include <chrono>
#include <filesystem>
#include <map>
#include <sstream>
using namespace std;
using Tex = id<MTLTexture>;
using CB = id<MTLCommandBuffer>;
using PS = id<MTLComputePipelineState>;
using RP = id<MTLRenderPipelineState>;
using Clock = chrono::steady_clock;
static double us(Clock::time_point t) {
    return chrono::duration<double, micro>(Clock::now() - t).count();
}
static void require(bool ok, string msg) {
    if (!ok) {
        fprintf(stderr, "%s\n", msg.c_str());
        exit(1);
    }
}
static double submit(CB cb) {
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted) {
        NSLog(@"%@", cb.error);
        exit(2);
    }
    require(cb.GPUEndTime > cb.GPUStartTime, "Missing GPU timestamps");
    return (cb.GPUEndTime - cb.GPUStartTime) * 1e6;
}
static int ceildiv(int n, int k) { return (n + k - 1) / k; }
struct Taps {
    int n;
    float scale;
    Float2 weights[96]{};
    Taps(double sigma, int t, int step, bool tent = false, int grid = 16, bool corners = false) {
        // Subtract variance of first reduction, projection and linear expansion.
        double variance =
            sigma * sigma -
            ((tent ? 2 * t * t + 1 : t * t - 1) + 3 * (grid * grid - t * t) + 2 * step * step) / 12.;
        if (corners)
            variance = sigma * sigma - (2 * grid * grid + 4 + 2 * step * step) / 12.;
        require(variance > 0, "Sigma too small");
        scale = float(grid) / step;
        int r = ceil(4.25 * sqrt(variance) / grid);
        n = r + 1;
        require(n <= 48, "Sigma too large");
        for (int k = 0; k < 2; k++) {
            double center = corners ? .5 + .5 * k : scale == 1 ? .5 : .25 + .5 * k;
            auto g = [&](int i) { return exp(-.5 * pow(grid * (i + .5 - center), 2) / variance); };
            double sum = 0;
            for (int j = 0; j < n; j++) {
                int i = j * 2 - r;
                double a = g(i), b = g(i + 1);
                weights[48 * k + j] = {(float)(i + .5 + b / (a + b)), float(a + b)};
                sum += a + b;
            }
            for (int j = 0; j < n; j++)
                weights[48 * k + j].y /= sum;
        }
    }
};
struct Kernel1D {
    int radius, stride;
    float weights[64]{};
    Kernel1D(double s, int step) {
        double variance = (s * s - (2 * 32 * 32 + 4 + 2 * step * step) / 12.) / 1024;
        require(variance > 0, "Insufficient width");
        radius = ceil(3.75 * sqrt(variance));
        stride = step / 16;
        require(radius <= 15, "Insufficient filter storage");
        for (int k = 0; k < 2; k++) {
            double sum = 0;
            for (int j = -radius; j <= radius; j++) {
                double t = exp(-.5 * pow(j - .5 * k, 2) / variance);
                weights[k * 32 + radius + j] = t;
                sum += t;
            }
            for (int j = 0; j <= 2 * radius; j++)
                weights[k * 32 + j] /= sum;
        }
    }
};
struct WeaveTaps {
    float f[6];
    WeaveTaps(double sigma) {
        double target = sigma * sigma / 1024 - .25, lo = 0, hi = 1, sum = 0, w[6];
        for (int k = 0; k < 48; k++) {
            double lambda = .5 * (lo + hi), v = 0;
            sum = 0;
            for (int i = 0; i < 6; i++) {
                double d = (i + .5) * (i + .5);
                w[i] = exp(-lambda * d);
                v += w[i] * d;
                sum += w[i];
            }
            if (v > target * sum)
                lo = lambda;
            else
                hi = lambda;
        }
        for (int i = 0; i < 3; i++) {
            double mass = w[2 * i] + w[2 * i + 1];
            f[i] = 2 * i + .5 + w[2 * i + 1] / mass;
            f[i + 3] = mass / (2 * sum);
        }
    }
};
struct GPU {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLLibrary> library;
    map<string, PS> compute;
    map<string, RP> render;
    GPU(string path) {
        NSError *err = nil;
        library = [d newLibraryWithURL:[NSURL fileURLWithPath:@(path.c_str())] error:&err];
        if (!library) {
            NSLog(@"%@", err);
            exit(3);
        }
    }
    PS kernel(string name) {
        PS __strong &s = compute[name];
        if (!s) {
            NSError *err = nil;
            auto f = [library newFunctionWithName:@(name.c_str())];
            require(f != nil, name);
            s = [d newComputePipelineStateWithFunction:f error:&err];
            if (!s) {
                NSLog(@"%@", err);
                exit(4);
            }
            require(s.threadExecutionWidth == 32, "Expected 32-lane SIMD");
        }
        return s;
    }
    RP draw(string name) {
        RP __strong &s = render[name];
        if (!s) {
            NSError *err = nil;
            auto desc = [MTLRenderPipelineDescriptor new];
            desc.vertexFunction = [library newFunctionWithName:@"cover"];
            desc.fragmentFunction = [library newFunctionWithName:@(name.c_str())];
            desc.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
            s = [d newRenderPipelineStateWithDescriptor:desc error:&err];
            if (!s) {
                NSLog(@"%@", err);
                exit(4);
            }
        }
        return s;
    }
    Tex tex(int w, int h, int u8 = 0,
            MTLTextureUsage usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite) {
        auto td = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:u8 == 10 ? MTLPixelFormatRGB10A2Unorm
                                               : u8     ? MTLPixelFormatRGBA8Unorm
                                                        : MTLPixelFormatRGBA16Float
                                         width:w
                                        height:h
                                     mipmapped:NO];
        td.storageMode = MTLStorageModePrivate;
        td.usage = usage;
        auto t = [d newTextureWithDescriptor:td];
        require(t != nil, "Texture allocation failed");
        return t;
    }
};
struct Pass {
    PS ps;
    Tex dest;
    MTLSize group;
    bool groups;
    int cells;
    int gx = 1, gy = 1;
    vector<uint8_t> args, second;
    template <typename T> void set(T const &a) {
        auto p = (const uint8_t *)&a;
        args.assign(p, p + sizeof(a));
    }
};
struct Plan {
    string name;
    MPSImageGaussianBlur *mps = nil;
    vector<Pass> passes;
    RP render = nil;
    bool rt = false, weighted = false;
    RP tile = nil, paint = nil;
    Tex memory = nil, partial = nil;
    uint32_t viewport[2]{};
    Float2 transform{};
    Plan(GPU &g, int w, int h, float sigma, string id) : name(id) {
        if (id == "mps") {
            mps = [[MPSImageGaussianBlur alloc] initWithDevice:g.d sigma:sigma];
            mps.edgeMode = MPSImageEdgeModeClamp;
            return;
        }
        rt = id.ends_with("_rt");
        if (rt)
            id.resize(id.size() - 3);
        bool ten = id.ends_with("_10");
        if (ten)
            id.resize(id.size() - 3);
        bool cs = id.ends_with("_cs");
        if (cs)
            id.resize(id.size() - 3);
        require(!rt || !cs, "Render-only usage incompatible with compute writes");
        auto add = [&](string kernel, Tex t, int x = 16, int y = 8, bool group = false) -> Pass & {
            passes.push_back(
                {g.kernel(kernel),
                 t,
                 MTLSizeMake(x, y, 1),
                 group,
                 kernel == "group8"                                                           ? 4
                 : kernel == "group16" || kernel == "padded16" || kernel.starts_with("splat") ? 2
                                                                                              : 1,
                 1,
                 1,
                 {},
                 {}});
            return passes.back();
        };
        auto show = [&](int step, float offset) {
            transform = {1.f / step, offset};
            if (cs)
                add("finish", nil).set(transform);
            else
                render = g.draw("displayGrid");
        };
        int a = ceildiv(w, 32), b = ceildiv(h, 32);
        if (id == "tile" || id == "weighted") {
            require(sigma == 64 && w % 32 == 0, "Weave tile configuration");
            weighted = id == "weighted";
            viewport[0] = w;
            viewport[1] = h;
            paint = g.draw(weighted ? "paintRaw" : "paint");
            auto td = [MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                             width:weighted ? w : (a + 2) * 32
                                            height:weighted ? ceildiv(h, 16) * 16 : (b + 2) * 32
                                         mipmapped:NO];
            td.usage = MTLTextureUsageRenderTarget;
            td.storageMode = MTLStorageModeMemoryless;
            memory = [g.d newTextureWithDescriptor:td];
            require(memory != nil, "Memoryless texture");
            auto desc = [MTLTileRenderPipelineDescriptor new];
            desc.tileFunction = [g.library newFunctionWithName:weighted ? @"reduceTent" : @"manyOnTile"];
            desc.threadgroupSizeMatchesTileSize = NO;
            desc.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
            NSError *err = nil;
            tile = [g.d newRenderPipelineStateWithTileDescriptor:desc
                                                         options:MTLPipelineOptionNone
                                                      reflection:nil
                                                           error:&err];
            if (!tile) {
                NSLog(@"%@", err);
                exit(5);
            }
            if (weighted) {
                partial = g.tex(2 * a + 2, 8 * (b + 2));
                add("joinTent", g.tex(a + 3, b + 3));
                add("smoothTent", g.tex(a + 1, b + 1, true)).set(uint32_t(255));
            } else {
                partial = g.tex(a + 2, b + 2);
                add("corners", g.tex(a + 1, b + 1, true));
            }
            render = g.draw("expandKnots");
            return;
        }
        if (id == "inline" || id == "live" || id == "g32" || id == "skip4" || id == "skip8") {
            require(sigma >= 48 && sigma <= 64, "Weave Live supports sigma 48 to 64");
            auto &p = add(id == "inline" ? "inlineLinear"
                          : id == "g32"  ? "group32"
                                         : id,
                          g.tex(a + 2, b + 2), 32, 1, true);
            if (id == "inline")
                p.set(uint64_t(0));
            if (sigma == 64)
                add("corners", g.tex(a + 1, b + 1, true));
            else
                add("liveWidth", g.tex(a + 1, b + 1, true)).set(WeaveTaps(sigma));
            if (cs)
                show(32, .5);
            else
                render = g.draw("expandKnots");
            return;
        }
        if (id == "dense" || id == "joint" || id == "reverse") {
            require(sigma == 64 && w % 32 == 0, "phase_study.mm configuration");
            uint32_t cw = a + 4, ch = b + 4;
            int pairs;
            auto weights = makeBilinearGaussian(sqrt(4. - 5. / 12 + 1. / (12 * 32 * 32)), pairs, true);
            BlurParams p{(uint32_t)w,
                         (uint32_t)h,
                         cw,
                         ch,
                         64,
                         0,
                         pairs,
                         32,
                         -2,
                         0,
                         0,
                         0,
                         id == "joint"     ? 1u
                         : id == "reverse" ? 2u
                                           : 16u};
            auto reduced = g.tex(cw, ch, true);
            if (id == "dense")
                add("hyperblur_direct_down_32x_simd", reduced, 32, 1, true).set(p);
            else
                add(id == "joint" ? "study_reduce" : "coverage32", reduced, 16, 16).set(p);
            auto &f = add("coarse_fused_residual_gaussian", g.tex(cw, ch, true), 16, 16, true);
            f.set(p);
            auto bytes = (uint8_t *)weights.data();
            f.second.assign(bytes, bytes + weights.size() * sizeof(Float2));
            p.residualSigma = 1.f / 48 + 1.f / (24 * 32 * 32);
            add("study_knots", g.tex(2 * cw + 1, 2 * ch + 1), 16, 16).set(p);
            if (rt)
                show(16, 4.5f);
            else
                add("study_linear", nil, 16, 16);
            return;
        }
        bool fused = id.ends_with("_f");
        if (fused)
            id.resize(id.size() - 2);
        if (id.starts_with("splat")) {
            int n = id.starts_with("splat16") ? 16 : 32;
            bool coarse = id.ends_with("_lo");
            if (coarse)
                id.resize(id.size() - 3);
            int step = coarse ? n : n / 2;
            int x = ceildiv(w, n), y = ceildiv(h, n);
            int gx = id == "splatP8"                                         ? 8
                     : id == "splatP4"                                       ? 4
                     : (id == "splatP2" || id == "splatR" || id == "splatM") ? 2
                                                                             : 1;
            int gy = gx == 2 || gx == 4 ? 2 : 1;
            auto &first = add(id, g.tex(2 * x + 4, 2 * y + 4), 32 * gx * gy, 1, true);
            first.gx = gx;
            first.gy = gy;
            Taps taps(sigma, 2, step, false, n, true);
            if (fused) {
                add("fuseX", g.tex(ceildiv(w, step) + 1, y + 3)).set(Kernel1D(sigma, step));
            } else {
                add("reconcile", g.tex(x + 3, y + 3));
                add("cornerX", g.tex(ceildiv(w, step) + 1, y + 3)).set(taps);
            }
            add("cornerY", g.tex(ceildiv(w, step) + 1, ceildiv(h, step) + 1, ten ? 10 : 0)).set(taps);
            show(step, .5);
            return;
        }
        int step = 8;
        if (id == "g8x" || id == "g16x")
            step = 16;
        if (id == "g8x" || id == "g16x") {
            int t = id == "g8x" ? 8 : 16;
            add(t == 8 ? "group8" : "padded16", g.tex(ceildiv(w, t) + 8, ceildiv(h, t) + 8), 32, 1,
                true);
            add(t == 8 ? "project32" : "project8", g.tex(a + 4, b + 4));
            Taps taps(sigma, t, step, false, 32);
            add("alongX", g.tex(ceildiv(w, step) + 2, b + 4)).set(taps);
            add("alongY", g.tex(ceildiv(w, step) + 2, ceildiv(h, step) + 2)).set(taps);
            show(step, 1);
            return;
        }
        if (id == "g16" || id == "g8")
            step = 16;
        if (id.ends_with("_16")) {
            step = 16;
            id.resize(id.size() - 3);
        }
        int t = id == "c4" || id == "t4"     ? 4
                : id == "c8" || id == "g8"   ? 8
                : id == "b16" || id == "g16" ? 16
                                             : 0;
        require(t > 0, "Unknown method " + id);
        int nx = ceildiv(w, 16) + 4, ny = ceildiv(h, 16) + 4;
        if (t != 16) {
            if (id == "g8")
                add("group8", g.tex(ceildiv(w, t) + 8, ceildiv(h, t) + 8), 32, 1, true);
            else
                add(id == "t4" ? "tent4"
                    : t == 4   ? "box4"
                               : "box8",
                    g.tex(ceildiv(w, t) + 8, ceildiv(h, t) + 8));
            add(t == 4 ? "project16" : "project8", g.tex(nx, ny));
        } else if (id == "g16")
            add("group16", g.tex(nx, ny), 32, 1, true);
        else
            add("box16", g.tex(nx, ny));
        Taps taps(sigma, t, step, id == "t4");
        int kx = ceildiv(w, step) + 2, ky = ceildiv(h, step) + 2;
        add("alongX", g.tex(kx, ny)).set(taps);
        add("alongY", g.tex(kx, ky)).set(taps);
        show(step, 1);
    }
    void encode(CB cb, Tex src, Tex dst) const {
        if (mps) {
            [mps encodeToCommandBuffer:cb sourceTexture:src destinationTexture:dst];
            return;
        }
        if (tile) {
            auto rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = memory;
            rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            rp.colorAttachments[0].storeAction = MTLStoreActionDontCare;
            rp.tileWidth = 32;
            rp.tileHeight = weighted ? 16 : 32;
            if (!weighted)
                rp.threadgroupMemoryLength = 128;
            auto draw = [cb renderCommandEncoderWithDescriptor:rp];
            require(draw.tileWidth == rp.tileWidth && draw.tileHeight == rp.tileHeight,
                    "Unexpected tile shape");
            [draw setRenderPipelineState:paint];
            [draw setFragmentTexture:src atIndex:0];
            uint64_t shift = 0;
            if (!weighted)
                [draw setFragmentBytes:&shift length:8 atIndex:0];
            [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [draw setRenderPipelineState:tile];
            if (weighted)
                [draw setTileBytes:viewport length:8 atIndex:0];
            else
                [draw setThreadgroupMemoryLength:128 offset:0 atIndex:0];
            [draw setTileTexture:partial atIndex:0];
            [draw dispatchThreadsPerTile:MTLSizeMake(16, weighted ? 8 : 16, 1)];
            [draw endEncoding];
            src = partial;
        }
        auto e = [cb computeCommandEncoder];
        for (auto &p : passes) {
            Tex t = p.dest ?: dst;
            [e setComputePipelineState:p.ps];
            [e setTexture:src atIndex:0];
            [e setTexture:t atIndex:1];
            if (!p.args.empty())
                [e setBytes:p.args.data() length:p.args.size() atIndex:0];
            if (!p.second.empty())
                [e setBytes:p.second.data() length:p.second.size() atIndex:1];
            MTLSize size = MTLSizeMake(t.width, t.height, 1);
            if (p.groups) {
                if (p.cells > 1)
                    size = MTLSizeMake(ceildiv(t.width, p.cells * p.gx),
                                       ceildiv(t.height, p.cells * p.gy), 1);
                if (p.group.height > 1)
                    size = MTLSizeMake(ceildiv(t.width, 16), ceildiv(t.height, 16), 1);
                [e dispatchThreadgroups:size threadsPerThreadgroup:p.group];
            } else
                [e dispatchThreads:size threadsPerThreadgroup:p.group];
            src = t;
        }
        [e endEncoding];
        if (render) {
            auto desc = [MTLRenderPassDescriptor renderPassDescriptor];
            desc.colorAttachments[0].texture = dst;
            desc.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            desc.colorAttachments[0].storeAction = MTLStoreActionStore;
            auto draw = [cb renderCommandEncoderWithDescriptor:desc];
            [draw setRenderPipelineState:render];
            [draw setFragmentTexture:src atIndex:0];
            if (transform.x)
                [draw setFragmentBytes:&transform length:sizeof(transform) atIndex:0];
            [draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [draw endEncoding];
        }
    }
};

struct IO {
    GPU &g;
    int w, h;
    size_t bytes;
    MTLSize size;
    id<MTLBuffer> staging;
    Tex src, dst, rt;
    IO(GPU &g, int w, int h) : g(g), w(w), h(h), bytes(size_t(w) * h * 4), size(MTLSizeMake(w, h, 1)) {
        staging = [g.d newBufferWithLength:bytes options:MTLResourceStorageModeShared];
        src = g.tex(w, h, true, MTLTextureUsageShaderRead);
        rt = g.tex(w, h, true, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
        dst =
            g.tex(w, h, true,
                  MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite);
    }
    double transfer(Tex t, bool up) {
        auto cb = [g.q commandBuffer];
        auto e = [cb blitCommandEncoder];
        if (up) {
            [e copyFromBuffer:staging
                       sourceOffset:0
                  sourceBytesPerRow:4 * w
                sourceBytesPerImage:bytes
                         sourceSize:size
                          toTexture:t
                   destinationSlice:0
                   destinationLevel:0
                  destinationOrigin:MTLOriginMake(0, 0, 0)];
        } else {
            [e copyFromTexture:t
                             sourceSlice:0
                             sourceLevel:0
                            sourceOrigin:MTLOriginMake(0, 0, 0)
                              sourceSize:size
                                toBuffer:staging
                       destinationOffset:0
                  destinationBytesPerRow:4 * w
                destinationBytesPerImage:bytes];
        }
        [e endEncoding];
        return submit(cb);
    }
    // Materialize an actual different, wrap-translated full frame before
    // every timed submission. No pan math or history inside any filter.
    double prepare(Tex base, int frame) {
        auto cb = [g.q commandBuffer];
        auto e = [cb blitCommandEncoder];
        int dx = (frame * 7 + 3) % w, dy = (frame * 5 + 1) % h;
        for (int x : {0, w - dx})
            for (int y : {0, h - dy}) {
                MTLSize s = MTLSizeMake(x ? dx : w - dx, y ? dy : h - dy, 1);
                if (s.width && s.height)
                    [e copyFromTexture:base
                              sourceSlice:0
                              sourceLevel:0
                             sourceOrigin:MTLOriginMake(x ? 0 : dx, y ? 0 : dy, 0)
                               sourceSize:s
                                toTexture:src
                         destinationSlice:0
                         destinationLevel:0
                        destinationOrigin:MTLOriginMake(x, y, 0)];
            }
        [e endEncoding];
        return submit(cb);
    }
};
int main(int argc, char **argv) {
    @autoreleasepool {
        require(argc >= 6, "run pipe|time W H sigma methods [seed warm measured file.rgba ...]");
        int w = atoi(argv[2]), h = atoi(argv[3]);
        require(w >= 16 && h >= 16 && w <= 8192 && h <= 8192, "Unsupported image size");
        float sigma = stof(argv[4]);
        require(sigma >= 20 && sigma <= 128, "Expected sigma 20 to 128");
        GPU g((filesystem::path(argv[0]).parent_path() / "gpu.metallib").string());
        IO io(g, w, h);
        vector<Plan> plans;
        istringstream list(argv[5]);
        for (string s; getline(list, s, ',');)
            plans.emplace_back(g, w, h, sigma, s);
        require(plans.size() > 0, "No plans");
        if (string(argv[1]) == "pipe") {
            while (true)
                @autoreleasepool {
                    size_t n = fread(io.staging.contents, 1, io.bytes, stdin);
                    if (n == 0)
                        return 0;
                    require(n == io.bytes, "Short input");
                    io.transfer(io.src, true);
                    for (auto &m : plans) {
                        auto cb = [g.q commandBuffer];
                        m.encode(cb, io.src, m.rt ? io.rt : io.dst);
                        submit(cb);
                        io.transfer(m.rt ? io.rt : io.dst, false);
                        require(fwrite(io.staging.contents, 1, io.bytes, stdout) == io.bytes,
                                "Short output");
                    }
                    fflush(stdout);
                }
        }
        const bool batch = string(argv[1]) == "batch";
        require(argc >= 10 && (batch || string(argv[1]) == "time"), "Missing timing arguments");
        int seed = atoi(argv[6]), warm = atoi(argv[7]), count = atoi(argv[8]);
        fprintf(stderr, "%s %dx%d sigma %.2f seed %d\n", g.d.name.UTF8String, w, h, sigma, seed);
        vector<Tex> bases;
        vector<string> scenes;
        for (int k = 9; k < argc; k++) {
            auto f = fopen(argv[k], "rb");
            require(f && fread(io.staging.contents, 1, io.bytes, f) == io.bytes && getc(f) == EOF,
                    argv[k]);
            fclose(f);
            bases.push_back(g.tex(w, h, true, MTLTextureUsageShaderRead));
            scenes.push_back(filesystem::path(argv[k]).stem().string());
            io.transfer(bases.back(), true);
        }
        int B = batch ? 4 : 1;
        vector<Tex> frames{io.src};
        for (int i = 1; i < B; i++)
            frames.push_back(g.tex(w, h, true, MTLTextureUsageShaderRead));
        mt19937 rng(seed);
        vector<int> order(plans.size());
        iota(order.begin(), order.end(), 0);
        printf("seed,w,h,sigma,scene,frame,slot,method,prepare_us,gpu_us,encode_us,wall_us,thermal\n");
        for (int i = -warm; i < count; i++) {
            int j = (i + warm) % bases.size();
            shuffle(order.begin(), order.end(), rng);
            double prep = 0;
            if (batch) {
                for (int k = 0; k < B; k++) {
                    io.src = frames[k];
                    prep +=
                        io.prepare(bases[(j + k) % bases.size()], (i + warm) * B + k + seed % 107) / B;
                }
            }
            int slot = 0;
            for (int index : order)
                @autoreleasepool {
                    auto &m = plans[index];
                    if (!batch)
                        prep = io.prepare(bases[j], i + warm + seed % 107);
                    auto start = Clock::now();
                    auto cb = [g.q commandBuffer];
                    for (auto input : frames)
                        m.encode(cb, input, m.rt ? io.rt : io.dst);
                    double enc = us(start) / B;
                    double gpu = submit(cb) / B;
                    double wall = us(start) / B;
                    printf("%d,%d,%d,%g,%s,%d,%d,%s,%.3f,%.3f,%.3f,%.3f,%ld\n", seed, w, h, sigma,
                           batch ? "batch4" : scenes[j].c_str(), i, slot++, m.name.c_str(), prep, gpu,
                           enc, wall, (long)NSProcessInfo.processInfo.thermalState);
                }
        }
        // Blit costs for data already in shared memory. No filesystem I/O here.
        io.transfer(io.rt, true);
        io.transfer(io.dst, true);
        for (int i = -3; i < 15; i++)
            for (int kind : {0, 1, 2})
                @autoreleasepool {
                    bool up = kind == 0;
                    auto start = Clock::now();
                    double gpu = io.transfer(up ? io.src : kind == 1 ? io.dst : io.rt, up);
                    double wall = us(start);
                    printf("%d,%d,%d,%g,staging,%d,-1,%s,0,%.3f,0,%.3f,%ld\n", seed, w, h, sigma, i,
                           up          ? "upload"
                           : kind == 1 ? "download"
                                       : "download_rt",
                           gpu, wall, (long)NSProcessInfo.processInfo.thermalState);
                }
    }
}
