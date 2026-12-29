#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

struct BlurParams {
    uint width;
    uint height;
    uint coarseW;
    uint coarseH;
    float sigma;
    float residualSigma;
    int radius;
    int scale;
    float kawaseOffset;
    float scrollX;
    float scrollY;
    uint frameIdx;
    uint sparseMode;
};

constant sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler linPixSampler(coord::pixel, address::clamp_to_edge, filter::linear);

// Interleaved Gradient Noise (Jorge Jimenez, SIGGRAPH 2014)
inline float ign(float2 p) {
    return fract(52.9829189f * fract(0.06711056f * p.x + 0.00583715f * p.y));
}

// ============================================================================
// 0. Challenging Synthetic 4K Test Scene (Gradients + Bokeh + 1px UI + 2px Checkerboard)
// ============================================================================
kernel void generate_test_image(
    texture2d<half, access::write> outTex [[texture(0)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;

    if (p.sparseMode > 0) {
        uint coordinate = p.sparseMode == 1 ? gid.x : (p.sparseMode == 2 ? gid.y : gid.x + gid.y);
        half v = ((coordinate & 31) == p.frameIdx) ? 1.0h : 0.0h;
        if (p.sparseMode >= 4) {
            // Period-32 pattern aliases to a coarse 4-cycle. The period-128
            // counterexample follows the varying footprint phase itself.
            uint i=(gid.y >> 1) & 15u;
            uint j=((gid.x+p.frameIdx) >> 1) & 15u;
            uint phase=j ^ (reverse_bits(i)>>28) ^ ((popcount(i)&1u)?15u:0u);
            uint cell=((gid.x>>5)&3u)*4u+((gid.y>>5)&3u);
            v=(p.sparseMode==4 ? phase < 4u : phase == cell) ? 1.0h : 0.0h;
        }
        outTex.write(half4(v,v,v,1),gid);
        return;
    }
    float2 px = float2(gid) + float2(p.scrollX, p.scrollY);
    float2 uv = px / float2(p.width, p.height);

    float3 col = mix(float3(0.08, 0.12, 0.28), float3(0.85, 0.32, 0.45), fract(uv.y));
    col = mix(col, float3(0.15, 0.72, 0.68), 0.5 + 0.5 * sin(uv.x * 6.28318 + uv.y * 3.14159));

    float wave = 0.5 + 0.18 * sin(uv.x * 9.0) * cos(uv.y * 5.0);
    if (uv.y > wave) col = mix(col, float3(0.12, 0.18, 0.35), 0.65);

    float aspect = float(p.width) / float(p.height);
    if (length((uv - float2(0.25, 0.30)) * float2(aspect, 1.0)) < 0.08) col = float3(1.0, 0.92, 0.45);
    if (length((uv - float2(0.72, 0.28)) * float2(aspect, 1.0)) < 0.06) col = float3(0.35, 0.95, 1.0);
    if (length((uv - float2(0.50, 0.65)) * float2(aspect, 1.0)) < 0.10) col = float3(1.0, 0.25, 0.55);

    // High-frequency UI stress region: 1px hairlines + simulated 2px text strokes
    if (uv.x > 0.05 && uv.x < 0.45 && uv.y > 0.55 && uv.y < 0.92) {
        col = float3(0.12, 0.13, 0.16);
        int ix = int(floor(px.x));
        int iy = int(floor(px.y));
        if ((ix % 64 == 0) || (iy % 32 == 0)) col = float3(0.95, 0.96, 1.0);
        if ((iy % 16 >= 4 && iy % 16 <= 6) && ((ix / 3) % 5 != 0)) col = float3(0.92, 0.94, 0.98);
    }

    // Worst-case 2px checkerboard patch
    if (uv.x > 0.65 && uv.x < 0.92 && uv.y > 0.60 && uv.y < 0.90) {
        int cx = int(floor(px.x / 2.0));
        int cy = int(floor(px.y / 2.0));
        col = ((cx + cy) & 1) ? float3(0.95, 0.95, 0.95) : float3(0.05, 0.05, 0.05);
    }

    outTex.write(half4(half3(col), 1.0h), gid);
}

// ============================================================================
// 1. Compute Copy & Reference Gaussian
// ============================================================================
kernel void compute_copy(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    outTex.write(inTex.read(gid), gid);
}

kernel void ref_gaussian_h(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    constant float* weights [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    int R = p.radius, w = int(p.width);
    float4 sum = inTex.read(gid) * weights[0];
    for (int i = 1; i <= R; ++i) {
        sum += (inTex.read(uint2(max(int(gid.x) - i, 0), gid.y)) +
                inTex.read(uint2(min(int(gid.x) + i, w - 1), gid.y))) * weights[i];
    }
    outTex.write(sum, gid);
}

kernel void ref_gaussian_v(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    constant float* weights [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    int R = p.radius, h = int(p.height);
    float4 sum = inTex.read(gid) * weights[0];
    for (int i = 1; i <= R; ++i) {
        sum += (inTex.read(uint2(gid.x, max(int(gid.y) - i, 0))) +
                inTex.read(uint2(gid.x, min(int(gid.y) + i, h - 1)))) * weights[i];
    }
    outTex.write(sum, gid);
}

kernel void bilinear_gaussian_h(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    float2 center = float2(gid) + 0.5f;
    half4 sum = inTex.sample(linPixSampler, center) * half(taps[0].x);
    for (int i = 1; i <= p.radius; ++i) {
        sum += (inTex.sample(linPixSampler, center + float2(taps[i].y, 0.0f)) +
                inTex.sample(linPixSampler, center - float2(taps[i].y, 0.0f))) * half(taps[i].x);
    }
    outTex.write(sum, gid);
}

kernel void bilinear_gaussian_v(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    float2 center = float2(gid) + 0.5f;
    half4 sum = inTex.sample(linPixSampler, center) * half(taps[0].x);
    for (int i = 1; i <= p.radius; ++i) {
        sum += (inTex.sample(linPixSampler, center + float2(0.0f, taps[i].y)) +
                inTex.sample(linPixSampler, center - float2(0.0f, taps[i].y))) * half(taps[i].x);
    }
    outTex.write(sum, gid);
}

kernel void kawase_down(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(ow, oh);
    float2 hp = 0.5f / float2(inTex.get_width(), inTex.get_height()) * p.kawaseOffset;
    half4 sum = inTex.sample(linSampler, uv) * 4.0h
              + inTex.sample(linSampler, uv - hp)
              + inTex.sample(linSampler, uv + hp)
              + inTex.sample(linSampler, uv + float2(hp.x, -hp.y))
              + inTex.sample(linSampler, uv - float2(hp.x, -hp.y));
    outTex.write(sum * 0.125h, gid);
}

kernel void kawase_up(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(ow, oh);
    float2 hp = 0.5f / float2(inTex.get_width(), inTex.get_height()) * p.kawaseOffset;
    half4 sum = inTex.sample(linSampler, uv + float2(-hp.x * 2.0f, 0.0f))
              + inTex.sample(linSampler, uv + float2(-hp.x, hp.y)) * 2.0h
              + inTex.sample(linSampler, uv + float2(0.0f, hp.y * 2.0f))
              + inTex.sample(linSampler, uv + float2(hp.x, hp.y)) * 2.0h
              + inTex.sample(linSampler, uv + float2(hp.x * 2.0f, 0.0f))
              + inTex.sample(linSampler, uv + float2(hp.x, -hp.y)) * 2.0h
              + inTex.sample(linSampler, uv + float2(0.0f, -hp.y * 2.0f))
              + inTex.sample(linSampler, uv + float2(-hp.x, -hp.y)) * 2.0h;
    outTex.write(sum * (1.0h / 12.0h), gid);
}

kernel void box_down_2x(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    outTex.write(inTex.sample(linPixSampler, (float2(gid) + 0.5f) * 2.0f), gid);
}

// Cubic B-spline reconstruction, four bilinear instructions.
inline void reconstruct(texture2d<half, access::sample> inTex,
                        texture2d<half, access::write> outTex,
                        uint2 gid, float scale, float guard) {
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    float2 texSize = float2(inTex.get_width(), inTex.get_height());
    float2 invTexSize = 1.0f / texSize;
    float2 texPos = (float2(gid)+0.5f)/scale + guard - 0.5f;
    float2 i = floor(texPos);
    float2 f = texPos - i;
    float2 f2 = f * f, f3 = f2 * f;
    float2 w0 = (1.0f / 6.0f) * (-f3 + 3.0f * f2 - 3.0f * f + 1.0f);
    float2 w1 = (1.0f / 6.0f) * (3.0f * f3 - 6.0f * f2 + 4.0f);
    float2 w2 = (1.0f / 6.0f) * (-3.0f * f3 + 3.0f * f2 + 3.0f * f + 1.0f);
    float2 w3 = (1.0f / 6.0f) * f3;
    float2 g0 = w0 + w1, g1 = w2 + w3;
    float2 h0 = (w1 / g0) - 0.5f + i;
    float2 h1 = (w3 / g1) + 1.5f + i;
    half4 s00 = inTex.sample(linSampler, h0 * invTexSize);
    half4 s10 = inTex.sample(linSampler, float2(h1.x, h0.y) * invTexSize);
    half4 s01 = inTex.sample(linSampler, float2(h0.x, h1.y) * invTexSize);
    half4 s11 = inTex.sample(linSampler, h1 * invTexSize);
    outTex.write(mix(mix(s11, s01, half(g0.x)), mix(s10, s00, half(g0.x)), half(g0.y)), gid);
}

kernel void cubic_bspline_upsample(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]) {
    // Benchmark widths are divisible by the physical scale.
    reconstruct(inTex,outTex,gid,round(float(outTex.get_width()) / inTex.get_width()),0);
}

kernel void cubic_guarded32(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]) {
    reconstruct(inTex,outTex,gid,32,2);
}

// ============================================================================
// Experimental SRAM-cached analytic cubic B-spline upsampler
//   For scale S = 8, 16, 32: A 16x16 output tile (256 threads) only needs a tiny
//   5x5 (S=8) or 4x4 (S=16,32) coarse patch!
//   Stages a 6x6 patch in shared memory,
//   evaluating the exact 2D Cubic B-Spline in pure FP16 FMA from shared memory.
// ============================================================================
kernel void cubic_bspline_upsample_sram(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 tid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]])
{
    // Worst case S=8 -> 16/8 = 2 coarse cells wide + 3 halo = 5x5 -> 6x6 safe pad (288 bytes!)
    threadgroup half4 patch[6][6];

    float2 scaleRatio = float2(inTex.get_width(), inTex.get_height()) / float2(p.width, p.height);
    float2 tileTopLeftCoarse = (float2(tgId * 16) + 0.5f) * scaleRatio - 0.5f;
    int2 baseCoarse = int2(floor(tileTopLeftCoarse)) - int2(1, 1);

    int cw = int(inTex.get_width()) - 1;
    int ch = int(inTex.get_height()) - 1;

    // Only 36 threads out of 256 load the entire 6x6 coarse patch ONCE (zero TMU bottleneck!)
    if (tid.x < 6 && tid.y < 6) {
        int2 cpos = clamp(baseCoarse + int2(tid), int2(0), int2(cw, ch));
        patch[tid.y][tid.x] = inTex.read(uint2(cpos));
    }

    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (gid.x >= p.width || gid.y >= p.height) return;

    float2 pos = (float2(gid) + 0.5f) * scaleRatio - 0.5f;
    int2 iPos = int2(floor(pos));
    half2 f = half2(pos - float2(iPos));
    half2 f2 = f * f;
    half2 f3 = f2 * f;

    half2 w0 = (1.0h / 6.0h) * (-f3 + 3.0h * f2 - 3.0h * f + 1.0h);
    half2 w1 = (1.0h / 6.0h) * (3.0h * f3 - 6.0h * f2 + 4.0h);
    half2 w2 = (1.0h / 6.0h) * (-3.0h * f3 + 3.0h * f2 + 3.0h * f + 1.0h);
    half2 w3 = (1.0h / 6.0h) * f3;

    int2 loc = (iPos - 1) - baseCoarse; // 0..2

    // Pure FP16 FMA separable evaluation from 288-byte on-chip SRAM!
    half4 r0 = patch[loc.y + 0][loc.x + 0] * w0.x + patch[loc.y + 0][loc.x + 1] * w1.x
             + patch[loc.y + 0][loc.x + 2] * w2.x + patch[loc.y + 0][loc.x + 3] * w3.x;
    half4 r1 = patch[loc.y + 1][loc.x + 0] * w0.x + patch[loc.y + 1][loc.x + 1] * w1.x
             + patch[loc.y + 1][loc.x + 2] * w2.x + patch[loc.y + 1][loc.x + 3] * w3.x;
    half4 r2 = patch[loc.y + 2][loc.x + 0] * w0.x + patch[loc.y + 2][loc.x + 1] * w1.x
             + patch[loc.y + 2][loc.x + 2] * w2.x + patch[loc.y + 2][loc.x + 3] * w3.x;
    half4 r3 = patch[loc.y + 3][loc.x + 0] * w0.x + patch[loc.y + 3][loc.x + 1] * w1.x
             + patch[loc.y + 3][loc.x + 2] * w2.x + patch[loc.y + 3][loc.x + 3] * w3.x;

    half4 res = r0 * w0.y + r1 * w1.y + r2 * w2.y + r3 * w3.y;
    outTex.write(res, gid);
}

// ============================================================================
// Method A v3: HyperBlur-Matrix v3 (32x32 Output Tile Banded simdgroup_half8x8!)
//   Cuts halo read amplification from 4.0x (16x16) down to 2.25x (32x32)!
//   48x48 input -> 48x32 mid -> 32x32 output in ONE SINGLE PASS!
//   Threadgroup = 256 threads (8 SIMD groups):
//     - Phase 1: 6 row-blocks of 8 x 4 col-blocks of 8 (each SIMD does 3 blocks!)
//     - Phase 2: 4 row-blocks of 8 x 4 col-blocks of 8 (each SIMD does 2 blocks!)
//     - Banded sparsity: only 3 non-zero kb blocks per output block (50% of 6 skipped!!)
// ============================================================================
kernel void hyperblur_simdgroup_matrix_v3(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    device const half* matG [[buffer(0)]], // 32x48 FP16 banded Toeplitz Gaussian matrix
    constant BlurParams& p [[buffer(1)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint tid1d [[thread_index_in_threadgroup]],
    uint simdId [[simdgroup_index_in_threadgroup]])
{
    // 48*48*2 = 4608B per channel -> 13.8KB for R,G,B + 3KB shared mid reused per channel = 16.8KB!
    threadgroup half inBuf[3][48 * 48];
    threadgroup half midBuf[48 * 32]; // 3072 bytes reused sequentially per channel!

    int tileX = int(tgId.x * 32) - 8;
    int tileY = int(tgId.y * 32) - 8;
    int maxX = int(p.width) - 1;
    int maxY = int(p.height) - 1;

    // 256 threads load 48*48 = 2304 pixels (9 pixels per thread!)
    for (int k = 0; k < 9; ++k) {
        int idx = int(tid1d) + k * 256;
        int ly = idx / 48;
        int lx = idx - ly * 48;
        uint2 srcPos = uint2(clamp(tileX + lx, 0, maxX), clamp(tileY + ly, 0, maxY));
        half4 c = inTex.read(srcPos);
        inBuf[0][idx] = c.r;
        inBuf[1][idx] = c.g;
        inBuf[2][idx] = c.b;
    }

    threadgroup_barrier(mem_flags::mem_threadgroup);

    // Process R, G, B reusing midBuf (keeps SRAM <= 16.8 KB for high M3 occupancy!)
    // Store 32x32 output directly into first 1024 elements of inBuf[ch] after Phase 2!
    for (int ch = 0; ch < 3; ++ch) {
        // Phase 1: mid (48x32) = in (48x48) * G^T (48x32)
        // 6 row-blocks (0..5) x 4 col-blocks (0..3) = 24 blocks of 8x8 -> 8 SIMDs do 3 blocks each!
        for (int b = 0; b < 3; ++b) {
            int blk = int(simdId) + b * 8; // 0..23
            int rb = blk >> 2;             // 0..5
            int cb = blk & 3;              // 0..3
            simdgroup_half8x8 acc(0.0h);
            // Banded sparsity: col-block cb (cols cb*8..cb*8+7 of G) only has non-zeros in kb in [cb, cb+2]!
            for (int kb = cb; kb <= cb + 2; ++kb) {
                simdgroup_half8x8 aMat, bMat;
                simdgroup_load(aMat, inBuf[ch] + (rb * 8) * 48 + kb * 8, 48);
                simdgroup_load(bMat, matG + (cb * 8) * 48 + kb * 8, 48, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc, aMat, bMat, acc);
            }
            simdgroup_store(acc, midBuf + (rb * 8) * 32 + cb * 8, 32);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        // Phase 2: out (32x32) = G (32x48) * mid (48x32)
        // 4 row-blocks (0..3) x 4 col-blocks (0..3) = 16 blocks of 8x8 -> 8 SIMDs do 2 blocks each!
        for (int b = 0; b < 2; ++b) {
            int blk = int(simdId) + b * 8; // 0..15
            int rb = blk >> 2;             // 0..3
            int cb = blk & 3;              // 0..3
            simdgroup_half8x8 acc(0.0h);
            for (int kb = rb; kb <= rb + 2; ++kb) {
                simdgroup_half8x8 gMat, mMat;
                simdgroup_load(gMat, matG + (rb * 8) * 48 + kb * 8, 48);
                simdgroup_load(mMat, midBuf + (kb * 8) * 32 + cb * 8, 32);
                simdgroup_multiply_accumulate(acc, gMat, mMat, acc);
            }
            simdgroup_store(acc, inBuf[ch] + (rb * 8) * 32 + cb * 8, 32);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    // 256 threads write 32x32 = 1024 output pixels (4 pixels/thread)
    for (int k = 0; k < 4; ++k) {
        int idx = int(tid1d) + k * 256;
        int ly = idx >> 5;
        int lx = idx & 31;
        uint2 dst = uint2(tgId.x * 32 + lx, tgId.y * 32 + ly);
        if (dst.x < p.width && dst.y < p.height) {
            outTex.write(half4(inBuf[0][idx], inBuf[1][idx], inBuf[2][idx], 1.0h), dst);
        }
    }
}

// ============================================================================
// Method C v2: Blue-Noise Rotated Centrosymmetric Sub-Nyquist (BN-RC)!
//   Eliminates periodic beating against 1px lines & 2px checkerboards while
//   preserving EXACT zero-mean center-of-mass and 90-98% bandwidth reduction!
// ============================================================================

// Exact 16x SIMD Butterfly (100% coverage)
kernel void hyperblur_direct_down_16x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint blockInSimd = lane >> 4;
    uint subLane = lane & 15;
    uint2 coarseId = uint2(tgId.x * 2 + blockInSimd, tgId.y);
    if (coarseId.x >= p.coarseW || coarseId.y >= p.coarseH) return;

    uint subX = subLane & 3;
    uint subY = subLane >> 2;
    float2 base = float2(coarseId) * 16.0f + float2(subX, subY) * 4.0f;

    half4 localSum = (inTex.sample(linPixSampler, base + float2(1.0f, 1.0f))
                    + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
                    + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f))
                    + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f))) * 0.25h;

    localSum += simd_shuffle_xor(localSum, 1);
    localSum += simd_shuffle_xor(localSum, 2);
    localSum += simd_shuffle_xor(localSum, 4);
    localSum += simd_shuffle_xor(localSum, 8);

    if (subLane == 0) outTex.write(localSum * 0.0625h, coarseId);
}

// Direct 1x -> 1/16x BN-RC Sub-Nyquist (8-tap 12.5% and 4-tap 6.25%!)
kernel void hyperblur_direct_down_16x_bnrc(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 c = float2(gid) * 16.0f + 8.0f; // Exact block center

    // Non-periodic blue-noise angle in [0, pi/2) + slight radial dither
    float bn1 = ign(float2(gid));
    float bn2 = ign(float2(gid) + float2(17.0f, 31.0f));
    float angle1 = bn1 * 1.5707963f; // [0, pi/2)

    if (p.sparseMode == 3) {
        // 12.5% BN-RC8: Two concentric blue-noise rotated centrosymmetric crosses (8 bilinear taps = 32/256 px)
        // Outer ring r1 ~ 5.8, inner ring r2 ~ 2.4 rotated by 45 deg + blue-noise jitter!
        float r1 = 5.2f + bn2 * 1.4f;
        float r2 = 2.0f + (1.0f - bn2) * 1.2f;
        float angle2 = angle1 + 0.78539816f; // +45 deg

        float2 u1 = r1 * float2(cos(angle1), sin(angle1));
        float2 v1 = float2(-u1.y, u1.x);
        float2 u2 = r2 * float2(cos(angle2), sin(angle2));
        float2 v2 = float2(-u2.y, u2.x);

        half4 sum = inTex.sample(linPixSampler, c + u1)
                  + inTex.sample(linPixSampler, c - u1)
                  + inTex.sample(linPixSampler, c + v1)
                  + inTex.sample(linPixSampler, c - v1)
                  + inTex.sample(linPixSampler, c + u2)
                  + inTex.sample(linPixSampler, c - u2)
                  + inTex.sample(linPixSampler, c + v2)
                  + inTex.sample(linPixSampler, c - v2);
        outTex.write(sum * 0.125h, gid);
    } else if (p.sparseMode == 4) {
        // 6.25% BN-RC4: Single blue-noise rotated centrosymmetric cross (4 bilinear taps = 16/256 px!)
        // Radius chosen so E[r^2] matches uniform 16x16 block variance (r ~ 4.8..6.2)!
        float r = 4.2f + bn2 * 2.2f;
        float2 u = r * float2(cos(angle1), sin(angle1));
        float2 v = float2(-u.y, u.x);

        half4 sum = inTex.sample(linPixSampler, c + u)
                  + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v)
                  + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
    } else {
        // 3.125% BN-RC2: Blue-noise antithetic pair (2 bilinear taps = 8/256 px!)
        float angleFull = bn1 * 3.1415926f;
        float r = 3.5f + bn2 * 3.0f;
        float2 u = r * float2(cos(angleFull), sin(angleFull));
        half4 sum = inTex.sample(linPixSampler, c + u)
                  + inTex.sample(linPixSampler, c - u);
        outTex.write(sum * 0.5h, gid);
    }
}

// Direct 1x -> 1/32x Exact SIMD + BN-RC8 (3.125%) + BN-RC4 (1.56%)
kernel void hyperblur_direct_down_32x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint2 coarseId = tgId;
    if (coarseId.x >= p.coarseW || coarseId.y >= p.coarseH) return;
    uint sx = lane & 3, sy = lane >> 2;
    float2 base = (float2(coarseId) + min(0.0f,p.kawaseOffset)) * 32.0f + float2(sx * 8, sy * 4);
    half4 sum = inTex.sample(linPixSampler, base + float2(1.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(5.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(7.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f))
              + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f))
              + inTex.sample(linPixSampler, base + float2(5.0f, 3.0f))
              + inTex.sample(linPixSampler, base + float2(7.0f, 3.0f));
    half4 total = simd_sum(sum * 0.125h);
    if (lane == 0) outTex.write(total * (1.0h / 32.0h), coarseId);
}

kernel void hyperblur_direct_down_32x_bnrc(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 cell = float2(gid) + min(0.0f,p.kawaseOffset);
    float2 c = cell * 32.0f + 16.0f;
    float bn1 = ign(cell);
    float bn2 = ign(cell + float2(17.0f, 31.0f));
    float angle1 = bn1 * 1.5707963f;

    if (p.sparseMode == 4) {
        // 3.125% BN-RC8 (8 bilinear taps = 32/1024 px!)
        float r1 = 10.5f + bn2 * 3.0f;
        float r2 = 4.2f + (1.0f - bn2) * 2.5f;
        float angle2 = angle1 + 0.78539816f;
        float2 u1 = r1 * float2(cos(angle1), sin(angle1));
        float2 v1 = float2(-u1.y, u1.x);
        float2 u2 = r2 * float2(cos(angle2), sin(angle2));
        float2 v2 = float2(-u2.y, u2.x);
        half4 sum = inTex.sample(linPixSampler, c + u1) + inTex.sample(linPixSampler, c - u1)
                  + inTex.sample(linPixSampler, c + v1) + inTex.sample(linPixSampler, c - v1)
                  + inTex.sample(linPixSampler, c + u2) + inTex.sample(linPixSampler, c - u2)
                  + inTex.sample(linPixSampler, c + v2) + inTex.sample(linPixSampler, c - v2);
        outTex.write(sum * 0.125h, gid);
    } else {
        // 1.56% BN-RC4 (4 bilinear taps = 16/1024 px!)
        float r = 8.5f + bn2 * 4.5f;
        float2 u = r * float2(cos(angle1), sin(angle1));
        float2 v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
    }
}

// Single-Pass Fused 2D Residual Gaussian on Coarse Grid
kernel void coarse_fused_residual_gaussian(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant BlurParams& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 tid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]])
{
    threadgroup half4 smem[40][16];
    int numPairs = p.radius;
    int vHalo = (numPairs > 0) ? min(int(ceil(taps[numPairs].y + 0.5f)), 12) : 0;

    int baseX = int(tgId.x * 16 + tid.x);
    int baseY = int(tgId.y * 16) - vHalo;
    int totalRows = 16 + 2 * vHalo;

    for (int r = int(tid.y); r < totalRows; r += 16) {
        float2 center = float2(float(baseX) + 0.5f, float(baseY + r) + 0.5f);
        half4 sum = inTex.sample(linPixSampler, center) * half(taps[0].x);
        for (int i = 1; i <= numPairs; ++i) {
            sum += (inTex.sample(linPixSampler, center + float2(taps[i].y, 0.0f)) +
                    inTex.sample(linPixSampler, center - float2(taps[i].y, 0.0f))) * half(taps[i].x);
        }
        smem[r][tid.x] = sum;
    }

    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;

    int cy = int(tid.y) + vHalo;
    half4 vsum = smem[cy][tid.x] * half(taps[0].x);
    for (int i = 1; i <= numPairs; ++i) {
        float off = taps[i].y;
        half wt = half(taps[i].x);
        int i0 = int(floor(off));
        half frac = half(off - float(i0));
        vsum += (mix(smem[cy + i0][tid.x], smem[cy + i0 + 1][tid.x], frac) +
                 mix(smem[cy - i0][tid.x], smem[cy - i0 - 1][tid.x], frac)) * wt;
    }
    outTex.write(vsum, gid);
}

// Same 16-footprint sampler and controls as coverage.cuh. One thread per tile.
kernel void coverage32(texture2d<half, access::sample> src [[texture(0)]],
                       texture2d<half, access::write> dst [[texture(1)]],
                       constant BlurParams& p [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    // Two extra cells outside each edge are reduced from clamped source
    // pixels, independent of the first/last interior tile averages.
    int2 cell = int2(gid) + int(min(0.0f,p.kawaseOffset));
    uint phase = ((uint(cell.x) & 3u) << 2) | (uint(cell.y) & 3u);
    if (p.sparseMode == 1) phase = uint(ign(float2(cell))*16);
    half4 sum = 0;
    for (uint i=0; i<16; ++i) {
        uint r = reverse_bits(i) >> 28;
        uint j = r ^ phase ^ ((p.sparseMode != 2 && (popcount(i) & 1u)) ? 15u : 0u);
        float2 off = p.sparseMode == 3 ? float2(i & 3u, i >> 2)*8 + 4 : float2(j,i)*2 + 1;
        sum += src.sample(linPixSampler, float2(cell*32) + off);
    }
    dst.write(sum * (1.0h/16),gid);
}
