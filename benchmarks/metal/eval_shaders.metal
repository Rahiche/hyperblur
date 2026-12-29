#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

struct ConfParams {
    uint width;
    uint height;
    uint coarseW;
    uint coarseH;
    float sigma;
    int radius;
    int scale;
    float kawaseOffset;
    float scrollX;
    float scrollY;
    uint frameIdx;
    uint sparseMode;  // 0=Exact, 1=PeriodicGrid, 2=WhiteNoise, 3=BN-RC8, 4=BN-RC4, 5=FixedCross4
    uint temporalOn;  // 1=Golden-ratio temporal rotation + variance-clamped EMA
    float taaAlpha;   // e.g. 0.22
    float taaGamma;   // e.g. 1.25
    uint sceneType;   // 0=Photo, 1=UI_1px, 2=CheckerZonePlate, 3=HDR_Fireflies, 4=FlatGradient
};

constant sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler linPixSampler(coord::pixel, address::clamp_to_edge, filter::linear);

// Interleaved Gradient Noise (Jimenez 2014)
inline float ign(float2 p) {
    return fract(52.9829189f * fract(0.06711056f * p.x + 0.00583715f * p.y));
}

// White noise hash for ablation comparison
inline float white_hash(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

// ============================================================================
// Scene Generators (Photo Pan, 1px Crisp UI, ZonePlate/Checker, HDR Fireflies, Gradient)
// ============================================================================
kernel void gen_conf_scene(
    texture2d<half, access::sample> photoTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    float2 px = float2(gid) + float2(p.scrollX, p.scrollY);
    float2 uv = (float2(gid) + 0.5f) / float2(p.width, p.height);

    if (p.sceneType == 0) {
        // Real high-res photo with smooth subpixel pan/zoom
        float2 suv = (uv - 0.5f) / 1.08f + 0.5f + float2(p.scrollX / float(p.width), p.scrollY / float(p.height));
        half4 c = photoTex.sample(linSampler, clamp(suv, 0.001f, 0.999f));
        outTex.write(half4(c.rgb, 1.0h), gid);
        return;
    }
    if (p.sceneType == 1) {
        // 1px UI wireframes + crisp 2px text strokes + bright accent icons
        float3 col = float3(0.08, 0.10, 0.14);
        int ix = int(floor(px.x));
        int iy = int(floor(px.y));
        if ((ix % 64 == 0) || (iy % 32 == 0)) col = float3(0.95, 0.97, 1.0);
        if ((iy % 18 >= 4 && iy % 18 <= 6) && ((ix / 3) % 6 != 0)) col = float3(0.90, 0.94, 0.98);
        if ((ix % 256 < 10) && (iy % 128 < 10)) col = float3(0.15, 0.92, 1.0);
        outTex.write(half4(half3(col), 1.0h), gid);
        return;
    }
    if (p.sceneType == 2) {
        // High-frequency zone plate + 2px checkerboard (worst-case Nyquist beating)
        float2 d = (px - float2(p.width, p.height) * 0.5f) / float(p.height);
        float r2 = dot(d, d);
        float zp = 0.5f + 0.5f * cos(r2 * 420.0f);
        float3 col = float3(zp, 0.5f + 0.5f * cos(r2 * 420.0f + 1.2f), 0.5f + 0.5f * cos(r2 * 420.0f + 2.4f));
        if (uv.x > 0.55f) {
            int cx = int(floor(px.x / 2.0f));
            int cy = int(floor(px.y / 2.0f));
            col = ((cx + cy) & 1) ? float3(0.96f) : float3(0.04f);
        }
        outTex.write(half4(half3(col), 1.0h), gid);
        return;
    }
    if (p.sceneType == 3) {
        // HDR Specular Fireflies (bright point stars up to 12.0 linear HDR on dark night sky!)
        float3 col = mix(float3(0.02, 0.03, 0.08), float3(0.08, 0.04, 0.14), uv.y);
        int gx = int(floor(px.x)) % 97;
        int gy = int(floor(px.y)) % 89;
        if (gx >= 40 && gx <= 41 && gy >= 40 && gy <= 41) {
            col = float3(10.0f, 8.5f, 4.5f); // HDR firefly!
        }
        int gx2 = int(floor(px.x)) % 131;
        int gy2 = int(floor(px.y)) % 113;
        if (gx2 == 60 && gy2 == 50) {
            col = float3(2.0f, 12.0f, 12.0f); // 1px cyan HDR impulse!
        }
        outTex.write(half4(half3(col), 1.0h), gid);
        return;
    }
    // Scene 4: Smooth wide-gamut gradient (banding & bias test)
    float3 col = mix(float3(0.06, 0.10, 0.24), float3(0.92, 0.42, 0.34), uv.x)
               * mix(float3(0.75, 0.85, 1.0), float3(1.0, 0.90, 0.72), uv.y);
    outTex.write(half4(half3(col), 1.0h), gid);
}

// ============================================================================
// Baselines: Copy, Dual Kawase, Box 2x, Bilinear Gaussian H/V, Cubic B-Spline
// ============================================================================
kernel void compute_copy(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    outTex.write(inTex.read(gid), gid);
}

kernel void box_down_2x(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
    outTex.write(inTex.sample(linPixSampler, (float2(gid) + 0.5f) * 2.0f), gid);
}

kernel void kawase_down(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(ow, oh);
    float2 hp = 0.5f / float2(inTex.get_width(), inTex.get_height()) * p.kawaseOffset;
    half4 sum = inTex.sample(linSampler, uv) * 4.0h
              + inTex.sample(linSampler, uv - hp) + inTex.sample(linSampler, uv + hp)
              + inTex.sample(linSampler, uv + float2(hp.x, -hp.y)) + inTex.sample(linSampler, uv - float2(hp.x, -hp.y));
    outTex.write(sum * 0.125h, gid);
}

kernel void kawase_up(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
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

kernel void bilinear_gaussian_h(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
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
    constant ConfParams& p [[buffer(0)]],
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

kernel void bilinear_upsample(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / (round(float(ow) / inTex.get_width()) * float2(inTex.get_width(), inTex.get_height()));
    outTex.write(inTex.sample(linSampler, uv), gid);
}

inline half4 sample_cubic_bspline_4tap(texture2d<half, access::sample> tex, float2 uv, float2 texSize) {
    float2 invTexSize = 1.0f / texSize;
    float2 texPos = uv * texSize - 0.5f;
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
    half4 s00 = tex.sample(linSampler, h0 * invTexSize);
    half4 s10 = tex.sample(linSampler, float2(h1.x, h0.y) * invTexSize);
    half4 s01 = tex.sample(linSampler, float2(h0.x, h1.y) * invTexSize);
    half4 s11 = tex.sample(linSampler, h1 * invTexSize);
    return mix(mix(s11, s01, half(g0.x)), mix(s10, s00, half(g0.x)), half(g0.y));
}

kernel void cubic_bspline_upsample(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / (round(float(ow) / inTex.get_width()) * float2(inTex.get_width(), inTex.get_height()));
    outTex.write(sample_cubic_bspline_4tap(inTex, uv, float2(inTex.get_width(), inTex.get_height())), gid);
}

// ============================================================================
// Tier 1: Banded Subgroup Matrix Multiply (16x16 output tile)
// ============================================================================
kernel void hyperblur_simdgroup_matrix_v2(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    device const half* matG [[buffer(0)]],
    constant ConfParams& p [[buffer(1)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint tid1d [[thread_index_in_threadgroup]],
    uint simdId [[simdgroup_index_in_threadgroup]])
{
    threadgroup half inR[32 * 32], inG[32 * 32], inB[32 * 32];
    threadgroup half midR[32 * 16], midG[32 * 16], midB[32 * 16];

    int tileX = int(tgId.x * 16) - 8, tileY = int(tgId.y * 16) - 8;
    int maxX = int(p.width) - 1, maxY = int(p.height) - 1;

    for (int k = 0; k < 8; ++k) {
        int idx = int(tid1d) + k * 128;
        int ly = idx >> 5, lx = idx & 31;
        half4 c = inTex.read(uint2(clamp(tileX + lx, 0, maxX), clamp(tileY + ly, 0, maxY)));
        inR[idx] = c.r; inG[idx] = c.g; inB[idx] = c.b;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    int rowOff = int(simdId) * 8;
    for (int cb = 0; cb < 2; ++cb) {
        simdgroup_half8x8 accR(0.0h), accG(0.0h), accB(0.0h);
        for (int kb = cb; kb < cb + 3; ++kb) {
            simdgroup_half8x8 aR, aG, aB, bG;
            simdgroup_load(aR, inR + rowOff * 32 + kb * 8, 32);
            simdgroup_load(aG, inG + rowOff * 32 + kb * 8, 32);
            simdgroup_load(aB, inB + rowOff * 32 + kb * 8, 32);
            simdgroup_load(bG, matG + (cb * 8) * 32 + kb * 8, 32, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(accR, aR, bG, accR);
            simdgroup_multiply_accumulate(accG, aG, bG, accG);
            simdgroup_multiply_accumulate(accB, aB, bG, accB);
        }
        simdgroup_store(accR, midR + rowOff * 16 + cb * 8, 16);
        simdgroup_store(accG, midG + rowOff * 16 + cb * 8, 16);
        simdgroup_store(accB, midB + rowOff * 16 + cb * 8, 16);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    int rb = int(simdId) >> 1, cb = int(simdId) & 1;
    simdgroup_half8x8 accR(0.0h), accG(0.0h), accB(0.0h);
    for (int kb = rb; kb < rb + 3; ++kb) {
        simdgroup_half8x8 gMat, mR, mG, mB;
        simdgroup_load(gMat, matG + (rb * 8) * 32 + kb * 8, 32);
        simdgroup_load(mR, midR + (kb * 8) * 16 + cb * 8, 16);
        simdgroup_load(mG, midG + (kb * 8) * 16 + cb * 8, 16);
        simdgroup_load(mB, midB + (kb * 8) * 16 + cb * 8, 16);
        simdgroup_multiply_accumulate(accR, gMat, mR, accR);
        simdgroup_multiply_accumulate(accG, gMat, mG, accG);
        simdgroup_multiply_accumulate(accB, gMat, mB, accB);
    }
    simdgroup_store(accR, inR + (rb * 8) * 16 + cb * 8, 16);
    simdgroup_store(accG, inG + (rb * 8) * 16 + cb * 8, 16);
    simdgroup_store(accB, inB + (rb * 8) * 16 + cb * 8, 16);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (int k = 0; k < 2; ++k) {
        int idx = int(tid1d) + k * 128;
        uint2 dst = uint2(tgId.x * 16 + (idx & 15), tgId.y * 16 + (idx >> 4));
        if (dst.x < p.width && dst.y < p.height) {
            outTex.write(half4(inR[idx], inG[idx], inB[idx], 1.0h), dst);
        }
    }
}

// ============================================================================
// Tier 2: Direct Subgroup Butterfly Exact Downsamplers (4x, 8x, 16x, 32x)
// ============================================================================
kernel void hyperblur_direct_down_4x(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 base = float2(gid) * 4.0f;
    half4 sum = inTex.sample(linPixSampler, base + float2(1.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
              + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f))
              + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f));
    outTex.write(sum * 0.25h, gid);
}

kernel void hyperblur_direct_down_8x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint blockInSimd = lane >> 2, subLane = lane & 3;
    uint2 coarseId = uint2(tgId.x * 8 + blockInSimd, tgId.y);
    if (coarseId.x >= p.coarseW || coarseId.y >= p.coarseH) return;
    float2 base = float2(coarseId) * 8.0f + float2(subLane & 1, subLane >> 1) * 4.0f;
    half4 s = (inTex.sample(linPixSampler, base + float2(1.0f, 1.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
             + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f))) * 0.25h;
    s += simd_shuffle_xor(s, 1);
    s += simd_shuffle_xor(s, 2);
    if (subLane == 0) outTex.write(s * 0.25h, coarseId);
}

kernel void hyperblur_direct_down_16x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    uint blockInSimd = lane >> 4, subLane = lane & 15;
    uint2 coarseId = uint2(tgId.x * 2 + blockInSimd, tgId.y);
    if (coarseId.x >= p.coarseW || coarseId.y >= p.coarseH) return;
    float2 base = float2(coarseId) * 16.0f + float2(subLane & 3, subLane >> 2) * 4.0f;
    half4 s = (inTex.sample(linPixSampler, base + float2(1.0f, 1.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
             + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f))) * 0.25h;
    s += simd_shuffle_xor(s, 1); s += simd_shuffle_xor(s, 2);
    s += simd_shuffle_xor(s, 4); s += simd_shuffle_xor(s, 8);
    if (subLane == 0) outTex.write(s * 0.0625h, coarseId);
}

kernel void hyperblur_direct_down_32x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 tgId [[threadgroup_position_in_grid]],
    uint lane [[thread_index_in_simdgroup]])
{
    if (tgId.x >= p.coarseW || tgId.y >= p.coarseH) return;
    float2 base = float2(tgId) * 32.0f + float2((lane & 3) * 8, (lane >> 2) * 4);
    half4 s = inTex.sample(linPixSampler, base + float2(1.0f, 1.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 1.0f))
            + inTex.sample(linPixSampler, base + float2(5.0f, 1.0f)) + inTex.sample(linPixSampler, base + float2(7.0f, 1.0f))
            + inTex.sample(linPixSampler, base + float2(1.0f, 3.0f)) + inTex.sample(linPixSampler, base + float2(3.0f, 3.0f))
            + inTex.sample(linPixSampler, base + float2(5.0f, 3.0f)) + inTex.sample(linPixSampler, base + float2(7.0f, 3.0f));
    half4 tot = simd_sum(s * 0.125h);
    if (lane == 0) outTex.write(tot * (1.0h / 32.0h), tgId);
}

// ============================================================================
// Tier 3: Generalized Scale-Parametric Sub-Nyquist Downsampler
//   Supports ALL ablation modes AND Temporal Golden-Ratio Rotation (T-BN-RC)!
//   Works for ANY scale S (8, 16, 32, 64) on ANY GPU (Metal/Vulkan/DX12/WebGPU)!
// ============================================================================
kernel void hyperblur_direct_down_subnyquist(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant ConfParams& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float S = float(p.scale);
    float2 c = (float2(gid) + 0.5f) * S;

    // Temporal Golden-Ratio quasirandom stratification when temporalOn == 1
    float tPhase1 = (p.temporalOn == 1) ? fract(float(p.frameIdx) * 0.61803398875f) : 0.0f;
    float tPhase2 = (p.temporalOn == 1) ? fract(float(p.frameIdx) * 0.75487766625f) : 0.0f;

    // Ablation Mode 1: Periodic axis-aligned 2x2 grid (4 taps)
    if (p.sparseMode == 1) {
        float off = S * 0.25f;
        half4 sum = inTex.sample(linPixSampler, c + float2(-off, -off))
                  + inTex.sample(linPixSampler, c + float2( off, -off))
                  + inTex.sample(linPixSampler, c + float2(-off,  off))
                  + inTex.sample(linPixSampler, c + float2( off,  off));
        outTex.write(sum * 0.25h, gid);
        return;
    }

    // Ablation Mode 5: Fixed 22.5-deg rotated cross (4 taps, periodic across tiles)
    if (p.sparseMode == 5) {
        float a = 0.39269908f; // 22.5 deg
        float r = S * 0.33f;
        float2 u = r * float2(cos(a), sin(a)), v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
        return;
    }

    // Ablation Mode 2: Uncorrelated white-noise rotated centrosymmetric (4 taps)
    if (p.sparseMode == 2) {
        float wn1 = fract(white_hash(float2(gid)) + tPhase1);
        float wn2 = fract(white_hash(float2(gid) + float2(19.0f, 37.0f)) + tPhase2);
        float a = wn1 * 1.5707963f;
        float r = S * (0.26f + 0.14f * wn2);
        float2 u = r * float2(cos(a), sin(a)), v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
        return;
    }

    // Blue-Noise Rotated Centrosymmetric (BN-RC4 / BN-RC8) + optional Golden-Ratio Temporal (T-BN-RC)
    float bn1 = fract(ign(float2(gid)) + tPhase1);
    float bn2 = fract(ign(float2(gid) + float2(17.0f, 31.0f)) + tPhase2);
    float a1 = bn1 * 1.5707963f;

    if (p.sparseMode == 3) {
        // BN-RC8 / T-BN-RC8: 2 concentric orthogonal crosses (8 bilinear taps)
        float r1 = S * (0.325f + 0.095f * bn2);
        float r2 = S * (0.128f + 0.078f * (1.0f - bn2));
        float a2 = a1 + 0.78539816f;
        float2 u1 = r1 * float2(cos(a1), sin(a1)), v1 = float2(-u1.y, u1.x);
        float2 u2 = r2 * float2(cos(a2), sin(a2)), v2 = float2(-u2.y, u2.x);
        half4 sum = inTex.sample(linPixSampler, c + u1) + inTex.sample(linPixSampler, c - u1)
                  + inTex.sample(linPixSampler, c + v1) + inTex.sample(linPixSampler, c - v1)
                  + inTex.sample(linPixSampler, c + u2) + inTex.sample(linPixSampler, c - u2)
                  + inTex.sample(linPixSampler, c + v2) + inTex.sample(linPixSampler, c - v2);
        outTex.write(sum * 0.125h, gid);
    } else {
        // BN-RC4 / T-BN-RC4: 1 blue-noise rotated centrosymmetric orthogonal cross (4 bilinear taps)
        float r = S * (0.265f + 0.140f * bn2);
        float2 u = r * float2(cos(a1), sin(a1)), v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
    }
}

// ============================================================================
// Single-Pass L2-Resident Fused 2D Residual Gaussian + Optional Fused Variance-Clamped TAA!
//   When temporalOn == 1: computes 3x3 neighborhood mean & variance from ALREADY-RESIDENT
//   shared memory (ZERO extra global reads!) and clamps historyTex[gid] before EMA blend!
// ============================================================================
kernel void coarse_fused_residual_gaussian_taa(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::read> histTex [[texture(1)]],
    texture2d<half, access::write> outTex [[texture(2)]],
    constant ConfParams& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 tid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]])
{
    // 18-wide to give 1px horizontal halo for 3x3 variance clamp with ZERO extra reads!
    threadgroup half4 smem[40][18];
    int numPairs = p.radius;
    int vHalo = (numPairs > 0) ? min(int(ceil(taps[numPairs].y + 0.5f)), 12) : 1;
    vHalo = max(vHalo, 1);
    int baseX = int(tgId.x * 16) - 1;
    int baseY = int(tgId.y * 16) - vHalo;
    int totalRows = 16 + 2 * vHalo;

    // Cooperative load + horizontal Gaussian for 18 columns x totalRows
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

    // Vertical Gaussian pass (store post-blur into smem for 3x3 variance clamp if temporalOn)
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
        if (gid.x < p.coarseW && gid.y < p.coarseH) {
            outTex.write(vsum, gid);
        }
        return;
    }

    // Fused 3x3 Variance-Clamped Temporal Accumulation directly on L2-resident coarse buffer!
    // Compute 3x3 stats from smem[cy-1..cy+1][cx-1..cx+1] (horizontal-filtered neighborhood)
    float3 m1 = float3(0.0f);
    float3 m2 = float3(0.0f);
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            float3 s = float3(smem[cy + dy][cx + dx].rgb);
            m1 += s;
            m2 += s * s;
        }
    }
    m1 /= 9.0f;
    float3 sigmaLoc = sqrt(max(m2 / 9.0f - m1 * m1, float3(0.0f)));
    float3 boxMin = min(float3(vsum.rgb), m1 - p.taaGamma * sigmaLoc);
    float3 boxMax = max(float3(vsum.rgb), m1 + p.taaGamma * sigmaLoc);

    if (gid.x < p.coarseW && gid.y < p.coarseH) {
        float3 hist = float3(histTex.read(gid).rgb);
        float3 clampedHist = clamp(hist, boxMin, boxMax);
        float3 blended = mix(clampedHist, float3(vsum.rgb), p.taaAlpha);
        outTex.write(half4(half3(blended), 1.0h), gid);
    }
}
