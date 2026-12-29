import Cocoa
import FlutterMacOS
import Metal
import MetalPerformanceShaders
import CoreGraphics
import CoreVideo

// ============================================================================
// Embedded Metal Shading Language (MSL) Kernels for HyperBlur Live Showcase
// ============================================================================
private let kHyperBlurMetalSource = """
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

struct Params {
    uint width;
    uint height;
    uint coarseW;
    uint coarseH;
    float sigma;
    int radius;
    int scale;
    float kawaseOffset;
    float time;
    float splitX;
    int compareMode; // 0 = Right is MPS Ground Truth, 1 = Right is Original Sharp, 2 = 10x Error Heatmap, 3 = Anti-Shimmer (Left Static BN-RC4 vs Right Active Stabilized)
    int sparseMode;  // 0 = Exact, 3 = BN-RC8, 4 = BN-RC4
    int isZeroCopy;  // 1 = Sample coarseTex via 4-tap Cubic B-Spline directly!
    int displayMode; // 0 = Liquid Glass Showcase, 1 = Full-Frame Split Comparator
    int sceneMode;   // 0 = Real Photo (Ken Burns), 1 = Animated 4K Bokeh & UI
    float viewportAspect;
    uint frameIdx;
    int temporalOn;  // 1 = Golden-ratio temporal rotation + variance-clamped adaptive EMA
    float taaAlpha;
    float taaGamma;
    float4 cardRect; // (x0, y0, x1, y1) normalized UV for draggable Liquid Glass Card
    float4 dockRect; // (x0, y0, x1, y1) normalized UV for bottom Liquid Glass Control Bar
};

constant sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler linPixSampler(coord::pixel, address::clamp_to_edge, filter::linear);

inline float ign(float2 p) {
    return fract(52.9829189f * fract(0.06711056f * p.x + 0.00583715f * p.y));
}

// Cinematic Ken Burns slow zoom & pan over real high-res photography into 4K/1080p srcTex
kernel void gen_photo_scene(
    texture2d<half, access::sample> photoTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    float2 uv = (float2(gid) + 0.5f) / float2(p.width, p.height);

    float t = p.time;
    float zoom = 1.05f + 0.035f * sin(t * 0.25f);
    float2 pan = float2(0.022f * sin(t * 0.21f), 0.014f * cos(t * 0.17f));
    float2 suv = (uv - 0.5f) / zoom + 0.5f + pan;

    float photoAspect = float(photoTex.get_width()) / max(1.0f, float(photoTex.get_height()));
    float dstAspect = float(p.width) / max(1.0f, float(p.height));
    if (photoAspect > dstAspect) {
        float scaleX = dstAspect / photoAspect;
        suv.x = (suv.x - 0.5f) * scaleX + 0.5f;
    } else {
        float scaleY = photoAspect / dstAspect;
        suv.y = (suv.y - 0.5f) * scaleY + 0.5f;
    }

    half4 col = photoTex.sample(linSampler, clamp(suv, 0.001f, 0.999f));
    outTex.write(half4(col.rgb, 1.0h), gid);
}

// Animated vibrant scene: Aurora waves + glowing bokeh orbs + scrolling crisp UI card & 1px lines
kernel void gen_live_scene(
    texture2d<half, access::write> outTex [[texture(0)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;

    float2 uv = float2(gid) / float2(p.width, p.height);
    float t = p.time;
    float aspect = float(p.width) / float(p.height);

    float3 col = mix(float3(0.04, 0.06, 0.14), float3(0.18, 0.07, 0.26), uv.y);
    float aurora = 0.5 + 0.5 * sin(uv.x * 5.0 + t * 0.7 + sin(uv.y * 4.0 - t * 0.5));
    col += float3(0.08, 0.45, 0.58) * pow(aurora, 2.2) * (1.0 - uv.y * 0.45);
    float ribbon = exp(-pow((uv.y - (0.35 + 0.12 * sin(uv.x * 6.0 + t))), 2.0) * 45.0);
    col += float3(0.98, 0.28, 0.58) * ribbon * 0.90;

    float2 c1 = float2(0.24 + 0.08 * sin(t * 0.8), 0.32 + 0.06 * cos(t * 0.6));
    float2 c2 = float2(0.73 + 0.07 * cos(t * 0.7), 0.28 + 0.08 * sin(t * 0.9));
    float2 c3 = float2(0.52 + 0.09 * sin(t * 0.5 + 1.5), 0.66 + 0.06 * cos(t * 0.8));
    float2 c4 = float2(0.84 + 0.04 * sin(t * 1.1), 0.74 + 0.05 * cos(t * 0.7));

    float d1 = length((uv - c1) * float2(aspect, 1.0));
    float d2 = length((uv - c2) * float2(aspect, 1.0));
    float d3 = length((uv - c3) * float2(aspect, 1.0));
    float d4 = length((uv - c4) * float2(aspect, 1.0));

    if (d1 < 0.078) col = mix(col, float3(1.0, 0.88, 0.38), smoothstep(0.078, 0.070, d1));
    if (d2 < 0.065) col = mix(col, float3(0.22, 0.95, 1.0), smoothstep(0.065, 0.057, d2));
    if (d3 < 0.095) col = mix(col, float3(1.0, 0.25, 0.55), smoothstep(0.095, 0.086, d3));
    if (d4 < 0.058) col = mix(col, float3(0.45, 1.0, 0.55), smoothstep(0.058, 0.050, d4));

    if (uv.x > 0.05 && uv.x < 0.42 && uv.y > 0.50 && uv.y < 0.84) {
        col = float3(0.08, 0.10, 0.15);
        int ix = int(gid.x);
        int iy = int(float(gid.y) + t * 48.0);
        if ((ix % 64 == 0) || (iy % 32 == 0)) col = float3(0.88, 0.92, 1.0);
        if ((iy % 18 >= 5 && iy % 18 <= 7) && ((ix / 4) % 7 != 0)) col = float3(0.92, 0.95, 1.0);
    }

    float ringD = abs(length((uv - float2(0.5, 0.32)) * float2(aspect, 1.0)) - 0.14);
    if (ringD < 0.004) col = float3(1.0, 1.0, 1.0);

    outTex.write(half4(half3(clamp(col, 0.0, 1.0)), 1.0h), gid);
}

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
    constant Params& p [[buffer(0)]],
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
    constant Params& p [[buffer(0)]],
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
    constant Params& p [[buffer(0)]],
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
    constant Params& p [[buffer(0)]],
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
    float2 uv = (float2(gid) + 0.5f) / float2(ow, oh);
    outTex.write(sample_cubic_bspline_4tap(inTex, uv, float2(inTex.get_width(), inTex.get_height())), gid);
}

// Tier 1: Banded simdgroup_half8x8 Matrix Blur
kernel void hyperblur_simdgroup_matrix_v2(
    texture2d<half, access::read> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    device const half* matG [[buffer(0)]],
    constant Params& p [[buffer(1)]],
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

// Tier 2 & 3: Direct SIMD-Butterfly & Blue-Noise Rotated Centrosymmetric (BN-RC) Downsamplers
kernel void hyperblur_direct_down_4x(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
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
    constant Params& p [[buffer(0)]],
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

kernel void hyperblur_direct_down_8x_bnrc(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 c = float2(gid) * 8.0f + 4.0f;
    float phi1 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.6180339887f) : 0.0f;
    float phi2 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.7548776662f) : 0.0f;
    float bn1 = fract(ign(float2(gid)) + phi1);
    float bn2 = fract(ign(float2(gid) + float2(17.0f, 31.0f)) + phi2);
    float a1 = bn1 * 1.5707963f;
    float r = 2.0f + bn2 * 1.2f;
    float2 u = r * float2(cos(a1), sin(a1)), v = float2(-u.y, u.x);
    half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
              + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
    outTex.write(sum * 0.25h, gid);
}

kernel void hyperblur_direct_down_16x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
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

kernel void hyperblur_direct_down_16x_bnrc(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 c = float2(gid) * 16.0f + 8.0f;
    float phi1 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.6180339887f) : 0.0f;
    float phi2 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.7548776662f) : 0.0f;
    float bn1 = fract(ign(float2(gid)) + phi1);
    float bn2 = fract(ign(float2(gid) + float2(17.0f, 31.0f)) + phi2);
    float a1 = bn1 * 1.5707963f;

    if (p.sparseMode == 3) {
        float r1 = 5.2f + bn2 * 1.4f, r2 = 2.0f + (1.0f - bn2) * 1.2f;
        float a2 = a1 + 0.78539816f;
        float2 u1 = r1 * float2(cos(a1), sin(a1)), v1 = float2(-u1.y, u1.x);
        float2 u2 = r2 * float2(cos(a2), sin(a2)), v2 = float2(-u2.y, u2.x);
        half4 sum = inTex.sample(linPixSampler, c + u1) + inTex.sample(linPixSampler, c - u1)
                  + inTex.sample(linPixSampler, c + v1) + inTex.sample(linPixSampler, c - v1)
                  + inTex.sample(linPixSampler, c + u2) + inTex.sample(linPixSampler, c - u2)
                  + inTex.sample(linPixSampler, c + v2) + inTex.sample(linPixSampler, c - v2);
        outTex.write(sum * 0.125h, gid);
    } else {
        float r = 4.2f + bn2 * 2.2f;
        float2 u = r * float2(cos(a1), sin(a1)), v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
    }
}

kernel void hyperblur_direct_down_32x_simd(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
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

kernel void hyperblur_direct_down_32x_bnrc(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;
    float2 c = float2(gid) * 32.0f + 16.0f;
    float phi1 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.6180339887f) : 0.0f;
    float phi2 = p.temporalOn != 0 ? fract(float(p.frameIdx & 1023u) * 0.7548776662f) : 0.0f;
    float bn1 = fract(ign(float2(gid)) + phi1);
    float bn2 = fract(ign(float2(gid) + float2(17.0f, 31.0f)) + phi2);
    float a1 = bn1 * 1.5707963f;

    if (p.sparseMode == 3) {
        float r1 = 10.5f + bn2 * 3.0f, r2 = 4.2f + (1.0f - bn2) * 2.5f;
        float a2 = a1 + 0.78539816f;
        float2 u1 = r1 * float2(cos(a1), sin(a1)), v1 = float2(-u1.y, u1.x);
        float2 u2 = r2 * float2(cos(a2), sin(a2)), v2 = float2(-u2.y, u2.x);
        half4 sum = inTex.sample(linPixSampler, c + u1) + inTex.sample(linPixSampler, c - u1)
                  + inTex.sample(linPixSampler, c + v1) + inTex.sample(linPixSampler, c - v1)
                  + inTex.sample(linPixSampler, c + u2) + inTex.sample(linPixSampler, c - u2)
                  + inTex.sample(linPixSampler, c + v2) + inTex.sample(linPixSampler, c - v2);
        outTex.write(sum * 0.125h, gid);
    } else {
        float r = 8.5f + bn2 * 4.5f;
        float2 u = r * float2(cos(a1), sin(a1)), v = float2(-u.y, u.x);
        half4 sum = inTex.sample(linPixSampler, c + u) + inTex.sample(linPixSampler, c - u)
                  + inTex.sample(linPixSampler, c + v) + inTex.sample(linPixSampler, c - v);
        outTex.write(sum * 0.25h, gid);
    }
}

// Single-Pass L2-Resident Fused 2D Residual Gaussian + Shared-Memory 3x3 Variance-Clamped Adaptive TAA
kernel void coarse_fused_residual_gaussian(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    texture2d<half, access::read> histInTex [[texture(2)]],
    constant Params& p [[buffer(0)]],
    constant float2* taps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]],
    uint2 tid [[thread_position_in_threadgroup]],
    uint2 tgId [[threadgroup_position_in_grid]])
{
    threadgroup half4 smem[40][16];
    int numPairs = p.radius;
    int vHalo = (numPairs > 0) ? min(int(ceil(taps[numPairs].y + 0.5f)), 12) : 0;
    int baseX = int(tgId.x * 16 + tid.x), baseY = int(tgId.y * 16) - vHalo;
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

    int cy = int(tid.y) + vHalo;
    half4 vsum = smem[cy][tid.x] * half(taps[0].x);
    for (int i = 1; i <= numPairs; ++i) {
        float off = taps[i].y; half wt = half(taps[i].x);
        int i0 = int(floor(off)); half frac = half(off - float(i0));
        vsum += (mix(smem[cy + i0][tid.x], smem[cy + i0 + 1][tid.x], frac) +
                 mix(smem[cy - i0][tid.x], smem[cy - i0 - 1][tid.x], frac)) * wt;
    }

    if (p.temporalOn == 0) {
        if (gid.x < p.coarseW && gid.y < p.coarseH) {
            outTex.write(vsum, gid);
        }
        return;
    }

    // Reuse smem[0..15][0..15] for zero-extra-DRAM 3x3 neighborhood variance clamping
    threadgroup_barrier(mem_flags::mem_threadgroup);
    smem[tid.y][tid.x] = vsum;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (gid.x >= p.coarseW || gid.y >= p.coarseH) return;

    int maxLx = min(15, int(p.coarseW) - 1 - int(tgId.x * 16));
    int maxLy = min(15, int(p.coarseH) - 1 - int(tgId.y * 16));
    float3 m1 = float3(0.0f);
    float3 m2 = float3(0.0f);
    for (int dy = -1; dy <= 1; ++dy) {
        int ny = clamp(int(tid.y) + dy, 0, maxLy);
        for (int dx = -1; dx <= 1; ++dx) {
            int nx = clamp(int(tid.x) + dx, 0, maxLx);
            float3 s = float3(smem[ny][nx].rgb);
            m1 += s;
            m2 += s * s;
        }
    }
    m1 *= (1.0f / 9.0f);
    m2 *= (1.0f / 9.0f);
    float3 sigmaLoc = sqrt(max(float3(0.0f), m2 - m1 * m1));

    float3 cur = float3(vsum.rgb);
    float3 hist = float3(histInTex.read(gid).rgb);
    float3 cMin = m1 - p.taaGamma * sigmaLoc;
    float3 cMax = m1 + p.taaGamma * sigmaLoc;
    float3 clampedHist = clamp(hist, cMin, cMax);

    // Adaptive motion-disocclusion alpha: smooth during slow motion, instant response on fast pans/cuts
    float motion = length(cur - hist) / max(0.025f, length(sigmaLoc));
    float effAlpha = mix(p.taaAlpha, 0.85f, smoothstep(1.6f, 4.5f, motion));
    float3 outRgb = mix(clampedHist, cur, effAlpha);
    outTex.write(half4(half3(outRgb), 1.0h), gid);
}

inline float sdRoundedBox(float2 pt, float2 halfSize, float radius) {
    float2 q = abs(pt) - halfSize + radius;
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - radius;
}

inline float3 applyVibrancy(float3 rgb, float satBoost) {
    float luma = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
    return clamp(mix(float3(luma), rgb, satBoost), 0.0f, 1.0f);
}

inline half4 sampleActiveBlur(
    texture2d<half, access::sample> algoFullTex,
    texture2d<half, access::sample> algoCoarseTex,
    float2 uv,
    constant Params& p)
{
    if (p.isZeroCopy == 1) {
        float2 cwch = float2(algoCoarseTex.get_width(), algoCoarseTex.get_height());
        float2 uvExact = (uv * float2(p.width, p.height)) / (cwch * float(max(1, p.scale)));
        return sample_cubic_bspline_4tap(algoCoarseTex, clamp(uvExact, 0.0f, 1.0f), cwch);
    }
    return algoFullTex.sample(linSampler, uv);
}

inline float3 shadeLiquidGlassPanel(
    float3 baseCol,
    float2 uv,
    float4 rect,
    float cornerR,
    float aspect,
    texture2d<half, access::sample> algoFullTex,
    texture2d<half, access::sample> algoCoarseTex,
    constant Params& p)
{
    float2 center = 0.5f * (rect.xy + rect.zw);
    float2 halfSz = 0.5f * (rect.zw - rect.xy);
    float2 pAspect = (uv - center) * float2(aspect, 1.0f);
    float2 hAspect = halfSz * float2(aspect, 1.0f);
    float sd = sdRoundedBox(pAspect, hAspect, cornerR);

    if (sd > 0.0f) {
        float2 shP = (uv - (center + float2(0.0f, 0.014f))) * float2(aspect, 1.0f);
        float shSd = sdRoundedBox(shP, hAspect, cornerR);
        float shadow = exp(-max(shSd, 0.0f) * 32.0f) * 0.45f;
        return baseCol * (1.0f - shadow);
    }

    float edgeDist = clamp(-sd / 0.036f, 0.0f, 1.0f);
    float bevel = pow(1.0f - edgeDist, 2.2f);
    float2 dir = normalize(pAspect + float2(1e-5f));
    float2 refractOff = -dir * bevel * float2(0.012f / aspect, 0.012f);

    float2 uvR = clamp(uv + refractOff * 1.22f, 0.001f, 0.999f);
    float2 uvG = clamp(uv + refractOff * 1.00f, 0.001f, 0.999f);
    float2 uvB = clamp(uv + refractOff * 0.80f, 0.001f, 0.999f);

    half4 sR = sampleActiveBlur(algoFullTex, algoCoarseTex, uvR, p);
    half4 sG = sampleActiveBlur(algoFullTex, algoCoarseTex, uvG, p);
    half4 sB = sampleActiveBlur(algoFullTex, algoCoarseTex, uvB, p);
    float3 glassRgb = float3(sR.r, sG.g, sB.b);

    glassRgb = applyVibrancy(glassRgb, 1.32f);
    float topGrad = clamp(1.0f - (uv.y - rect.y) / max(0.001f, rect.w - rect.y), 0.0f, 1.0f);
    glassRgb = mix(glassRgb, float3(0.95f, 0.98f, 1.0f), 0.08f + 0.10f * topGrad);

    float rim = smoothstep(-0.0065f, -0.0006f, sd);
    float topLight = clamp(0.45f + 0.55f * (-dir.y * 0.8f - dir.x * 0.4f), 0.25f, 1.0f);
    glassRgb += float3(0.90f, 0.96f, 1.0f) * rim * 0.55f * topLight;
    glassRgb += float3(0.32f, 0.85f, 1.0f) * bevel * 0.11f;

    float aa = smoothstep(0.0f, -0.0025f, sd);
    return mix(baseCol, clamp(glassRgb, 0.0f, 1.0f), aa);
}

// Final Display Compositor directly into Zero-Copy IOSurface BGRA8 FlutterTexture!
kernel void compose_split_display(
    texture2d<half, access::sample> sharpTex [[texture(0)]],
    texture2d<half, access::sample> mpsRefTex [[texture(1)]],
    texture2d<half, access::sample> algoFullTex [[texture(2)]],
    texture2d<half, access::sample> algoCoarseTex [[texture(3)]],
    texture2d<half, access::write> outDisplay [[texture(4)]],
    texture2d<half, access::sample> auxCoarseTex [[texture(5)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint dw = outDisplay.get_width(), dh = outDisplay.get_height();
    if (gid.x >= dw || gid.y >= dh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(dw, dh);

    if (p.displayMode == 0) {
        // MODE 0: PRACTICAL LIQUID GLASS SHOWCASE
        float3 col = float3(sharpTex.sample(linSampler, uv).rgb);
        float aspect = max(0.5f, p.viewportAspect);
        col = shadeLiquidGlassPanel(col, uv, p.dockRect, 0.036f, aspect, algoFullTex, algoCoarseTex, p);
        col = shadeLiquidGlassPanel(col, uv, p.cardRect, 0.044f, aspect, algoFullTex, algoCoarseTex, p);
        outDisplay.write(half4(half3(col), 1.0h), gid);
        return;
    }

    // MODE 1: FULL-FRAME SPLIT-SCREEN COMPARATOR
    half4 activeCol = sampleActiveBlur(algoFullTex, algoCoarseTex, uv, p);
    half4 refCol = mpsRefTex.sample(linSampler, uv);
    half4 leftCol = activeCol;
    half4 rightCol;
    if (p.compareMode == 0) {
        rightCol = refCol;
    } else if (p.compareMode == 1) {
        rightCol = sharpTex.sample(linSampler, uv);
    } else if (p.compareMode == 2) {
        float err = length(float3(activeCol.rgb) - float3(refCol.rgb)) * 10.0f;
        float3 heat = clamp(float3(err * 1.8f, err * 1.1f - 0.25f, 0.35f * sin(err * 3.14f)), 0.0f, 1.0f);
        rightCol = half4(half3(heat), 1.0h);
    } else {
        // compareMode == 3: Anti-Shimmer Side-by-Side (LEFT = Static BN-RC4, RIGHT = Active Stabilized Algorithm)
        float2 cwch = float2(auxCoarseTex.get_width(), auxCoarseTex.get_height());
        float2 uvExact = (uv * float2(p.width, p.height)) / (cwch * float(max(1, p.scale)));
        leftCol = sample_cubic_bspline_4tap(auxCoarseTex, clamp(uvExact, 0.0f, 1.0f), cwch);
        rightCol = activeCol;
    }

    half4 finalCol = (uv.x < p.splitX) ? leftCol : rightCol;

    if (abs(uv.x - p.splitX) * float(dw) < 2.0f) {
        finalCol = half4(0.20h, 0.94h, 1.0h, 1.0h);
    }

    outDisplay.write(finalCol, gid);
}
"""

struct MetalParams {
    var width: UInt32
    var height: UInt32
    var coarseW: UInt32
    var coarseH: UInt32
    var sigma: Float
    var radius: Int32
    var scale: Int32
    var kawaseOffset: Float
    var time: Float
    var splitX: Float
    var compareMode: Int32
    var sparseMode: Int32
    var isZeroCopy: Int32
    var displayMode: Int32
    var sceneMode: Int32
    var viewportAspect: Float
    var frameIdx: UInt32
    var temporalOn: Int32
    var taaAlpha: Float
    var taaGamma: Float
    var cardRect: SIMD4<Float>
    var dockRect: SIMD4<Float>
}

// ============================================================================
// Apple Silicon Metal 4 HyperBlur Engine — True Zero-Copy IOSurface FlutterTexture
// ============================================================================
class HyperBlurEngine: NSObject, FlutterTexture {
    let device: MTLDevice
    let queue: MTLCommandQueue

    // Triple-buffered Zero-Copy IOSurface CVPixelBuffers (1280x720 BGRA8) -> 0 bytes CPU copy!
    let displayW = 1280
    let displayH = 720
    var textureRegistry: FlutterTextureRegistry?
    var textureId: Int64 = -1
    var textureCache: CVMetalTextureCache?
    var pixelBuffers: [CVPixelBuffer] = []
    var cvMetalTextures: [CVMetalTexture] = []
    var displayTextures: [MTLTexture] = []
    let stateLock = NSLock()
    var frontIdx: Int = 0
    var nextWriteIdx: Int = 1
    var isFrameInFlight: Bool = false
    var pendingFastRecompose: Bool = false

    // Processing resolution (toggleable: 1920x1080 or 3840x2160 4K!)
    var procW: Int = 3840
    var procH: Int = 2160

    var photoTex: MTLTexture?
    var srcTex: MTLTexture!
    var mpsOutTex: MTLTexture!
    var algoOutTex: MTLTexture!
    var mip: [MTLTexture] = []
    var mipTmp: [MTLTexture] = []
    var histMip: [MTLTexture] = []
    var staticMip: [MTLTexture] = []
    var histValid: [Bool] = Array(repeating: false, count: 6)
    var frameCounter: UInt32 = 0
    var lastHistorySigma: Float = -1.0

    // Cached last blur state for instant <0.15ms drag re-composite
    var lastCoarseTex: MTLTexture!
    var lastAuxCoarseTex: MTLTexture!
    var lastIsZeroCopy: Bool = true
    var lastActiveScale: Int32 = 32
    var hasValidScene: Bool = false
    var mpsCountdown: Int = 0

    // Pipelines
    var psoGenPhoto: MTLComputePipelineState!
    var psoGenLive: MTLComputePipelineState!
    var psoCopy: MTLComputePipelineState!
    var psoBoxDown: MTLComputePipelineState!
    var psoKawDown: MTLComputePipelineState!
    var psoKawUp: MTLComputePipelineState!
    var psoBilinH: MTLComputePipelineState!
    var psoBilinV: MTLComputePipelineState!
    var psoCubicUp: MTLComputePipelineState!
    var psoMatrixV2: MTLComputePipelineState!
    var psoDir4: MTLComputePipelineState!
    var psoDir8Simd: MTLComputePipelineState!
    var psoDir8BNRC: MTLComputePipelineState!
    var psoDir16Simd: MTLComputePipelineState!
    var psoDir16BNRC: MTLComputePipelineState!
    var psoDir32Simd: MTLComputePipelineState!
    var psoDir32BNRC: MTLComputePipelineState!
    var psoCoarseFused: MTLComputePipelineState!
    var psoCompose: MTLComputePipelineState!

    // Cached MPS blur
    var cachedMpsSigma: Float = -1
    var cachedMpsBlur: MPSImageGaussianBlur?

    // Live state
    var currentAlgo: String = "tbnrc4_zc"
    var currentSigma: Float = 64.0
    var currentSplitX: Float = 0.52
    var currentCompareMode: Int32 = 0
    var currentDisplayMode: Int32 = 0 // 0 = Liquid Glass, 1 = Split Screen
    var currentSceneMode: Int32 = 0   // 0 = Real Photo, 1 = Animated Bokeh
    var viewportAspect: Float = 16.0 / 9.0
    var cardRect = SIMD4<Float>(0.27, 0.14, 0.73, 0.59)
    var dockRect = SIMD4<Float>(0.14, 0.79, 0.86, 0.94)
    var isAnimating: Bool = true
    var simTime: Float = 0.0
    var lastAlgoGpuMs: Double = 0.04
    var lastMpsGpuMs: Double = 1.68
    var lastCoarseW: Int = 120
    var lastCoarseH: Int = 68

    override init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let q = dev.makeCommandQueue() else {
            fatalError("Metal device unavailable")
        }
        self.device = dev
        self.queue = q
        super.init()

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &cache)
        self.textureCache = cache

        let pbAttrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        let texAttrs: [CFString: Any] = [
            kCVMetalTextureUsage: MTLTextureUsage.shaderRead.rawValue | MTLTextureUsage.shaderWrite.rawValue
        ]
        for _ in 0..<3 {
            var pb: CVPixelBuffer?
            let st = CVPixelBufferCreate(kCFAllocatorDefault, displayW, displayH, kCVPixelFormatType_32BGRA, pbAttrs as CFDictionary, &pb)
            guard st == kCVReturnSuccess, let pixelBuffer = pb else {
                fatalError("Failed to create IOSurface CVPixelBuffer")
            }
            var cvTex: CVMetalTexture?
            let tst = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache!, pixelBuffer, texAttrs as CFDictionary,
                .bgra8Unorm, displayW, displayH, 0, &cvTex
            )
            guard tst == kCVReturnSuccess, let cvMetal = cvTex, let mtlTex = CVMetalTextureGetTexture(cvMetal) else {
                fatalError("Failed to wrap CVPixelBuffer as Metal texture")
            }
            pixelBuffers.append(pixelBuffer)
            cvMetalTextures.append(cvMetal)
            displayTextures.append(mtlTex)
        }

        compileShaders()
        allocateProcessingTextures(w: procW, h: procH)
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        stateLock.lock()
        let pb = pixelBuffers[frontIdx]
        stateLock.unlock()
        return Unmanaged.passRetained(pb)
    }

    func loadSceneImage(data: Data) -> Bool {
        guard let nsImage = NSImage(data: data),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }
        let w = cgImage.width
        let h = cgImage.height
        let bytesPerRow = w * 4
        var rawBytes = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        // RGBA8888 (premultipliedLast, big-endian/default byte order) -> matches .rgba8Unorm directly!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &rawBytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return false }

        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: desc) else { return false }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: rawBytes, bytesPerRow: bytesPerRow)
        self.photoTex = tex
        resetTemporalHistory()
        return true
    }

    func resetTemporalHistory() {
        for i in 0..<histValid.count { histValid[i] = false }
    }

    private func makePrivateTex(w: Int, h: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        return device.makeTexture(descriptor: d)!
    }

    func allocateProcessingTextures(w: Int, h: Int) {
        procW = w
        procH = h
        srcTex = makePrivateTex(w: w, h: h)
        mpsOutTex = makePrivateTex(w: w, h: h)
        algoOutTex = makePrivateTex(w: w, h: h)
        mip.removeAll()
        mipTmp.removeAll()
        histMip.removeAll()
        staticMip.removeAll()
        for i in 0..<6 {
            let s = 1 << i
            let mw = max(1, (w + s - 1) / s)
            let mh = max(1, (h + s - 1) / s)
            mip.append(i == 0 ? srcTex : makePrivateTex(w: mw, h: mh))
            mipTmp.append(makePrivateTex(w: mw, h: mh))
            histMip.append(makePrivateTex(w: mw, h: mh))
            staticMip.append(makePrivateTex(w: mw, h: mh))
        }
        lastCoarseTex = mip[5]
        lastAuxCoarseTex = staticMip[5]
        hasValidScene = false
        mpsCountdown = 0
        resetTemporalHistory()
    }

    private func compileShaders() {
        do {
            let lib = try device.makeLibrary(source: kHyperBlurMetalSource, options: nil)
            func p(_ name: String) -> MTLComputePipelineState {
                let fn = lib.makeFunction(name: name)!
                return try! device.makeComputePipelineState(function: fn)
            }
            psoGenPhoto = p("gen_photo_scene")
            psoGenLive = p("gen_live_scene")
            psoCopy = p("compute_copy")
            psoBoxDown = p("box_down_2x")
            psoKawDown = p("kawase_down")
            psoKawUp = p("kawase_up")
            psoBilinH = p("bilinear_gaussian_h")
            psoBilinV = p("bilinear_gaussian_v")
            psoCubicUp = p("cubic_bspline_upsample")
            psoMatrixV2 = p("hyperblur_simdgroup_matrix_v2")
            psoDir4 = p("hyperblur_direct_down_4x")
            psoDir8Simd = p("hyperblur_direct_down_8x_simd")
            psoDir8BNRC = p("hyperblur_direct_down_8x_bnrc")
            psoDir16Simd = p("hyperblur_direct_down_16x_simd")
            psoDir16BNRC = p("hyperblur_direct_down_16x_bnrc")
            psoDir32Simd = p("hyperblur_direct_down_32x_simd")
            psoDir32BNRC = p("hyperblur_direct_down_32x_bnrc")
            psoCoarseFused = p("coarse_fused_residual_gaussian")
            psoCompose = p("compose_split_display")
        } catch {
            fatalError("Metal shader compile failed: \(error)")
        }
    }

    private func makeParams(coarseW: Int, coarseH: Int, sigma: Float, radius: Int32, scale: Int32,
                            kawaseOffset: Float, sparseMode: Int32, isZeroCopy: Int32,
                            temporalOn: Int32 = 0, taaAlpha: Float = 0.25, taaGamma: Float = 1.25) -> MetalParams {
        return MetalParams(
            width: UInt32(procW), height: UInt32(procH),
            coarseW: UInt32(coarseW), coarseH: UInt32(coarseH),
            sigma: sigma, radius: radius, scale: scale, kawaseOffset: kawaseOffset,
            time: simTime, splitX: currentSplitX, compareMode: currentCompareMode,
            sparseMode: sparseMode, isZeroCopy: isZeroCopy,
            displayMode: currentDisplayMode, sceneMode: currentSceneMode,
            viewportAspect: viewportAspect,
            frameIdx: frameCounter, temporalOn: temporalOn, taaAlpha: taaAlpha, taaGamma: taaGamma,
            cardRect: cardRect, dockRect: dockRect
        )
    }

    private func makeBilinearTaps(sigma: Float) -> ([SIMD2<Float>], Int32) {
        if sigma < 0.15 { return ([SIMD2<Float>(1.0, 0.0)], 0) }
        let R = max(1, Int(ceil(sigma * 3.0)))
        var w = [Double](repeating: 0, count: R + 1)
        var sum = 0.0
        for i in 0...R {
            let v = exp(-0.5 * Double(i * i) / Double(sigma * sigma))
            w[i] = v
            sum += (i == 0) ? v : 2.0 * v
        }
        for i in 0...R { w[i] /= sum }
        var taps: [SIMD2<Float>] = [SIMD2<Float>(Float(w[0]), 0.0)]
        var i = 1
        while i <= R {
            if i + 1 <= R {
                let ws = w[i] + w[i + 1]
                let off = (w[i] * Double(i) + w[i + 1] * Double(i + 1)) / ws
                taps.append(SIMD2<Float>(Float(ws), Float(off)))
            } else {
                taps.append(SIMD2<Float>(Float(w[i]), Float(i)))
            }
            i += 2
        }
        return (taps, Int32(taps.count - 1))
    }

    private func floatToHalfBits(_ val: Float) -> UInt16 {
        let bits = val.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xFF) - 127 + 15
        var mant = (bits >> 13) & 0x03FF
        if exp <= 0 {
            if exp < -10 { return sign }
            mant = ((bits & 0x007FFFFF) | 0x00800000) >> UInt32(14 - exp)
            return sign | UInt16(mant)
        } else if exp >= 31 {
            return sign | 0x7C00
        }
        return sign | UInt16(exp << 10) | UInt16(mant)
    }

    private func makeMatrix16x32(sigma: Float) -> [UInt16] {
        let R = 8
        var w = [Double](repeating: 0, count: 2 * R + 1)
        var sum = 0.0
        for i in -R...R {
            w[i + R] = exp(-0.5 * Double(i * i) / Double(sigma * sigma))
            sum += w[i + R]
        }
        for i in 0..<w.count { w[i] /= sum }
        var mat = [UInt16](repeating: 0, count: 16 * 32)
        for r in 0..<16 {
            for k in -R...R {
                let c = r + 8 + k
                if c >= 0 && c < 32 { mat[r * 32 + c] = floatToHalfBits(Float(w[k + R])) }
            }
        }
        return mat
    }

    private func getMps(sigma: Float) -> MPSImageGaussianBlur {
        if cachedMpsBlur == nil || abs(cachedMpsSigma - sigma) > 0.01 {
            let b = MPSImageGaussianBlur(device: device, sigma: sigma)
            b.edgeMode = .clamp
            cachedMpsBlur = b
            cachedMpsSigma = sigma
        }
        return cachedMpsBlur!
    }

    private func scaleLevel(for sigma: Float) -> Int {
        if sigma <= 5.5 { return 0 }
        if sigma <= 10.0 { return 2 }  // 1/4
        if sigma <= 20.0 { return 3 }  // 1/8
        if sigma <= 42.0 { return 4 }  // 1/16
        return 5                       // 1/32
    }

    private func encodeAlgorithm(cb: MTLCommandBuffer, algo: String, sigma: Float) -> (coarseTex: MTLTexture, isZeroCopy: Bool) {
        let kLevel = scaleLevel(for: sigma)

        if algo == "mps" {
            getMps(sigma: sigma).encode(commandBuffer: cb, sourceTexture: srcTex, destinationTexture: algoOutTex)
            return (srcTex, false)
        }

        if algo == "copy" {
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoCopy)
            enc.setTexture(srcTex, index: 0); enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
            return (srcTex, false)
        }

        if algo == "kawase" {
            let kawK = sigma <= 4.0 ? 1 : (sigma <= 14.0 ? 3 : (sigma <= 38.0 ? 4 : 5))
            let kawOff: Float = sigma <= 4.0 ? 1.0 : (sigma <= 14.0 ? 1.25 : (sigma <= 38.0 ? 1.75 : 2.15))
            var p = makeParams(coarseW: procW, coarseH: procH, sigma: sigma, radius: 0, scale: 1, kawaseOffset: kawOff, sparseMode: 0, isZeroCopy: 0)
            let enc = cb.makeComputeCommandEncoder()!
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setComputePipelineState(psoKawDown)
            for i in 0..<kawK {
                enc.setTexture(mip[i], index: 0); enc.setTexture(mip[i + 1], index: 1)
                enc.dispatchThreads(MTLSize(width: mip[i + 1].width, height: mip[i + 1].height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
            enc.setComputePipelineState(psoKawUp)
            for i in stride(from: kawK, through: 1, by: -1) {
                let inT = (i == kawK) ? mip[i] : mipTmp[i]
                let outT = (i == 1) ? algoOutTex! : mipTmp[i - 1]
                enc.setTexture(inT, index: 0); enc.setTexture(outT, index: 1)
                enc.dispatchThreads(MTLSize(width: outT.width, height: outT.height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
            enc.endEncoding()
            return (srcTex, false)
        }

        if algo == "matrix" || (kLevel == 0 && (algo.hasPrefix("hyper") || algo.hasPrefix("bnrc") || algo.hasPrefix("tbnrc"))) {
            let effSigma = min(sigma, 5.5)
            var mat = makeMatrix16x32(sigma: effSigma)
            var p = makeParams(coarseW: procW, coarseH: procH, sigma: effSigma, radius: 8, scale: 1, kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoMatrixV2)
            enc.setBytes(&mat, length: mat.count * MemoryLayout<UInt16>.stride, index: 0)
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 1)
            enc.setTexture(srcTex, index: 0); enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreadgroups(MTLSize(width: (procW + 15) / 16, height: (procH + 15) / 16, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
            enc.endEncoding()
            return (srcTex, false)
        }

        let effK = max(2, kLevel)
        let effS = 1 << effK
        let cw = max(1, (procW + effS - 1) / effS)
        let ch = max(1, (procH + effS - 1) / effS)
        let varRem = (Double(sigma) * Double(sigma) - Double(effS * effS - 1) / 12.0 - Double(effS * effS) / 3.0) / Double(effS * effS)
        let resSigma = varRem > 0.01 ? Float(sqrt(varRem)) : 0.0
        var (resTaps, resPairs) = makeBilinearTaps(sigma: resSigma)

        if algo == "smol" {
            let enc = cb.makeComputeCommandEncoder()!
            enc.setComputePipelineState(psoBoxDown)
            for i in 0..<effK {
                enc.setTexture(mip[i], index: 0); enc.setTexture(mip[i + 1], index: 1)
                enc.dispatchThreads(MTLSize(width: mip[i + 1].width, height: mip[i + 1].height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
            var p = makeParams(coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS), kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
            enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
            enc.setBytes(&resTaps, length: resTaps.count * MemoryLayout<SIMD2<Float>>.stride, index: 1)
            enc.setComputePipelineState(psoBilinH)
            enc.setTexture(mip[effK], index: 0); enc.setTexture(mipTmp[effK], index: 1)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.setComputePipelineState(psoBilinV)
            enc.setTexture(mipTmp[effK], index: 0); enc.setTexture(mip[effK], index: 1)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.setComputePipelineState(psoCubicUp)
            enc.setTexture(mip[effK], index: 0); enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            enc.endEncoding()
            return (mip[effK], false)
        }

        let isZC = algo.hasSuffix("_zc")
        let isTemporal = algo.hasPrefix("tbnrc")
        let sparseMode: Int32 = (algo.hasPrefix("bnrc8") || algo.hasPrefix("tbnrc8")) ? 3 : ((algo.hasPrefix("bnrc4") || algo.hasPrefix("tbnrc4")) ? 4 : 0)
        if isTemporal && abs(sigma - lastHistorySigma) > 2.5 {
            resetTemporalHistory()
            lastHistorySigma = sigma
        }
        let useHistBlend: Int32 = (isTemporal && histValid[effK]) ? 1 : 0
        var pDown = makeParams(coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS),
                               kawaseOffset: 1, sparseMode: sparseMode, isZeroCopy: isZC ? 1 : 0,
                               temporalOn: isTemporal ? 1 : 0)
        var pFused = makeParams(coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS),
                                kawaseOffset: 1, sparseMode: sparseMode, isZeroCopy: isZC ? 1 : 0,
                                temporalOn: useHistBlend, taaAlpha: 0.22, taaGamma: 1.25)

        let enc = cb.makeComputeCommandEncoder()!
        enc.setBytes(&pDown, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0); enc.setTexture(mip[effK], index: 1)

        if effS == 4 {
            enc.setComputePipelineState(psoDir4)
            enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        } else if effS == 8 {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir8Simd)
                enc.dispatchThreadgroups(MTLSize(width: (cw + 7) / 8, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir8BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        } else if effS == 16 {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir16Simd)
                enc.dispatchThreadgroups(MTLSize(width: (cw + 1) / 2, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir16BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        } else {
            if sparseMode == 0 {
                enc.setComputePipelineState(psoDir32Simd)
                enc.dispatchThreadgroups(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            } else {
                enc.setComputePipelineState(psoDir32BNRC)
                enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        }

        enc.setComputePipelineState(psoCoarseFused)
        enc.setBytes(&pFused, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setBytes(&resTaps, length: resTaps.count * MemoryLayout<SIMD2<Float>>.stride, index: 1)
        enc.setTexture(mip[effK], index: 0)
        enc.setTexture(mipTmp[effK], index: 1)
        enc.setTexture(histMip[effK], index: 2)
        enc.dispatchThreadgroups(MTLSize(width: (cw + 15) / 16, height: (ch + 15) / 16, depth: 1),
                                 threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))

        let finalCoarse: MTLTexture
        if isTemporal {
            swap(&mipTmp[effK], &histMip[effK])
            histValid[effK] = true
            finalCoarse = histMip[effK]
        } else {
            finalCoarse = mipTmp[effK]
        }

        if !isZC {
            enc.setComputePipelineState(psoCubicUp)
            enc.setTexture(finalCoarse, index: 0); enc.setTexture(algoOutTex, index: 1)
            enc.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }
        enc.endEncoding()
        return (finalCoarse, isZC)
    }

    // Encode static unstabilized BN-RC4 into staticMip[effK] for live Anti-Shimmer side-by-side comparison
    private func encodeStaticBNRC4Compare(cb: MTLCommandBuffer, sigma: Float) -> MTLTexture {
        let effK = max(2, scaleLevel(for: sigma))
        let effS = 1 << effK
        let cw = max(1, procW >> effK)
        let ch = max(1, procH >> effK)
        let varRem = (Double(sigma) * Double(sigma) - Double(effS * effS - 1) / 12.0 - Double(effS * effS) / 3.0) / Double(effS * effS)
        let resSigma = varRem > 0.01 ? Float(sqrt(varRem)) : 0.0
        var (resTaps, resPairs) = makeBilinearTaps(sigma: resSigma)
        var p = makeParams(coarseW: cw, coarseH: ch, sigma: sigma, radius: resPairs, scale: Int32(effS),
                           kawaseOffset: 1, sparseMode: 4, isZeroCopy: 1, temporalOn: 0)

        let enc = cb.makeComputeCommandEncoder()!
        enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0); enc.setTexture(mip[effK], index: 1)
        if effS == 4 {
            enc.setComputePipelineState(psoDir4)
        } else if effS == 8 {
            enc.setComputePipelineState(psoDir8BNRC)
        } else if effS == 16 {
            enc.setComputePipelineState(psoDir16BNRC)
        } else {
            enc.setComputePipelineState(psoDir32BNRC)
        }
        enc.dispatchThreads(MTLSize(width: cw, height: ch, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))

        enc.setComputePipelineState(psoCoarseFused)
        enc.setBytes(&p, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setBytes(&resTaps, length: resTaps.count * MemoryLayout<SIMD2<Float>>.stride, index: 1)
        enc.setTexture(mip[effK], index: 0)
        enc.setTexture(staticMip[effK], index: 1)
        enc.setTexture(histMip[effK], index: 2)
        enc.dispatchThreadgroups(MTLSize(width: (cw + 15) / 16, height: (ch + 15) / 16, depth: 1),
                                 threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        return staticMip[effK]
    }

    private func nextTargetBufferIndex() -> Int {
        stateLock.lock()
        var idx = nextWriteIdx
        if idx == frontIdx { idx = (idx + 1) % displayTextures.count }
        nextWriteIdx = (idx + 1) % displayTextures.count
        stateLock.unlock()
        return idx
    }

    // Ultra-fast <0.15ms Liquid Glass re-composite when user drags the card (reuses active 4K blur!)
    func updateCardRectFast(_ rect: SIMD4<Float>) {
        self.cardRect = rect
        stateLock.lock()
        if isFrameInFlight {
            pendingFastRecompose = true
            stateLock.unlock()
            return
        }
        if !hasValidScene || currentDisplayMode != 0 {
            stateLock.unlock()
            return
        }
        isFrameInFlight = true
        pendingFastRecompose = false
        stateLock.unlock()
        dispatchComposeOnly()
    }

    private func dispatchComposeOnly() {
        let targetIdx = nextTargetBufferIndex()
        let coarseTex = lastCoarseTex ?? srcTex!
        let auxCoarse = lastAuxCoarseTex ?? coarseTex
        let cbComp = queue.makeCommandBuffer()!
        var pComp = makeParams(coarseW: coarseTex.width, coarseH: coarseTex.height, sigma: currentSigma,
                               radius: 0, scale: lastActiveScale, kawaseOffset: 1, sparseMode: 0,
                               isZeroCopy: lastIsZeroCopy ? 1 : 0)
        let enc = cbComp.makeComputeCommandEncoder()!
        enc.setComputePipelineState(psoCompose)
        enc.setBytes(&pComp, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0)
        enc.setTexture(mpsOutTex, index: 1)
        enc.setTexture(algoOutTex, index: 2)
        enc.setTexture(coarseTex, index: 3)
        enc.setTexture(displayTextures[targetIdx], index: 4)
        enc.setTexture(auxCoarse, index: 5)
        enc.dispatchThreads(MTLSize(width: displayW, height: displayH, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()

        cbComp.addCompletedHandler { [weak self] _ in
            guard let self = self else { return }
            self.stateLock.lock()
            self.frontIdx = targetIdx
            let needsAgain = self.pendingFastRecompose
            self.pendingFastRecompose = false
            self.isFrameInFlight = needsAgain
            self.stateLock.unlock()
            DispatchQueue.main.async {
                self.textureRegistry?.textureFrameAvailable(self.textureId)
            }
            if needsAgain {
                self.dispatchComposeOnly()
            }
        }
        cbComp.commit()
    }

    // Async non-blocking 4K Metal render directly into Zero-Copy IOSurface FlutterTexture!
    func renderFrameAsync(dt: Float) -> [String: Any] {
        stateLock.lock()
        let busy = isFrameInFlight
        if !busy {
            isFrameInFlight = true
            pendingFastRecompose = false
        }
        let stats: [String: Any] = [
            "algoMs": lastAlgoGpuMs,
            "mpsMs": lastMpsGpuMs,
            "speedup": lastMpsGpuMs / max(0.001, lastAlgoGpuMs),
            "coarseW": lastCoarseW,
            "coarseH": lastCoarseH,
            "gpuName": device.name,
            "procW": procW,
            "procH": procH
        ]
        stateLock.unlock()
        if busy { return stats }

        if isAnimating { simTime += dt }
        frameCounter &+= 1
        let targetIdx = nextTargetBufferIndex()

        // 1. Generate live 4K/1080p scene (only when animating or first frame)
        if isAnimating || !hasValidScene {
            let cbGen = queue.makeCommandBuffer()!
            var pGen = makeParams(coarseW: 1, coarseH: 1, sigma: currentSigma, radius: 0, scale: 1, kawaseOffset: 1, sparseMode: 0, isZeroCopy: 0)
            let encGen = cbGen.makeComputeCommandEncoder()!
            if currentSceneMode == 0, let photo = photoTex {
                encGen.setComputePipelineState(psoGenPhoto)
                encGen.setBytes(&pGen, length: MemoryLayout<MetalParams>.stride, index: 0)
                encGen.setTexture(photo, index: 0)
                encGen.setTexture(srcTex, index: 1)
            } else {
                encGen.setComputePipelineState(psoGenLive)
                encGen.setBytes(&pGen, length: MemoryLayout<MetalParams>.stride, index: 0)
                encGen.setTexture(srcTex, index: 0)
            }
            encGen.dispatchThreads(MTLSize(width: procW, height: procH, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            encGen.endEncoding()
            cbGen.commit()
        }

        // 2. Run MPS Reference ONLY when visible in Split Compare OR periodically (every 45 frames) for live speedup telemetry!
        let needMpsVisible = (currentDisplayMode == 1 && (currentCompareMode == 0 || currentCompareMode == 2))
        let runMpsThisFrame = needMpsVisible || mpsCountdown <= 0 || !hasValidScene
        var cbMpsOpt: MTLCommandBuffer? = nil
        if runMpsThisFrame {
            let cbMps = queue.makeCommandBuffer()!
            getMps(sigma: currentSigma).encode(commandBuffer: cbMps, sourceTexture: srcTex, destinationTexture: mpsOutTex)
            cbMps.commit()
            cbMpsOpt = cbMps
            mpsCountdown = 45
        } else {
            mpsCountdown -= 1
        }

        // 3. Run Selected Algorithm (separately timed on GPU!)
        let cbAlgo = queue.makeCommandBuffer()!
        let (coarseTex, isZC) = encodeAlgorithm(cb: cbAlgo, algo: currentAlgo, sigma: currentSigma)
        cbAlgo.commit()

        let activeScale = Int32(1 << max(2, scaleLevel(for: currentSigma)))
        lastCoarseTex = coarseTex
        lastIsZeroCopy = isZC
        lastActiveScale = activeScale
        lastCoarseW = coarseTex.width
        lastCoarseH = coarseTex.height
        hasValidScene = true

        // 3b. Optional Static BN-RC4 reference for live Anti-Shimmer side-by-side comparison
        var auxCoarse: MTLTexture = coarseTex
        if currentDisplayMode == 1 && currentCompareMode == 3 {
            let cbStatic = queue.makeCommandBuffer()!
            auxCoarse = encodeStaticBNRC4Compare(cb: cbStatic, sigma: currentSigma)
            cbStatic.commit()
        }
        lastAuxCoarseTex = auxCoarse

        // 4. Composite Liquid Glass OR Split-Screen directly into IOSurface BGRA8 FlutterTexture!
        let cbComp = queue.makeCommandBuffer()!
        var pComp = makeParams(coarseW: coarseTex.width, coarseH: coarseTex.height, sigma: currentSigma,
                               radius: 0, scale: activeScale, kawaseOffset: 1, sparseMode: 0, isZeroCopy: isZC ? 1 : 0)
        let enc = cbComp.makeComputeCommandEncoder()!
        enc.setComputePipelineState(psoCompose)
        enc.setBytes(&pComp, length: MemoryLayout<MetalParams>.stride, index: 0)
        enc.setTexture(srcTex, index: 0)
        enc.setTexture(mpsOutTex, index: 1)
        enc.setTexture(algoOutTex, index: 2)
        enc.setTexture(coarseTex, index: 3)
        enc.setTexture(displayTextures[targetIdx], index: 4)
        enc.setTexture(auxCoarse, index: 5)
        enc.dispatchThreads(MTLSize(width: displayW, height: displayH, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()

        cbComp.addCompletedHandler { [weak self] _ in
            guard let self = self else { return }
            let algoMs = max(0.001, (cbAlgo.gpuEndTime - cbAlgo.gpuStartTime) * 1000.0)
            let mpsMsOpt = cbMpsOpt.map { max(0.001, ($0.gpuEndTime - $0.gpuStartTime) * 1000.0) }
            self.stateLock.lock()
            self.frontIdx = targetIdx
            self.lastAlgoGpuMs = algoMs
            if let m = mpsMsOpt { self.lastMpsGpuMs = m }
            let needsFast = self.pendingFastRecompose
            self.pendingFastRecompose = false
            self.isFrameInFlight = needsFast
            self.stateLock.unlock()

            DispatchQueue.main.async {
                self.textureRegistry?.textureFrameAvailable(self.textureId)
            }
            if needsFast {
                self.dispatchComposeOnly()
            }
        }
        cbComp.commit()

        return stats
    }

    func runSuiteBenchmark() -> [String: Double] {
        let algos = ["copy", "mps", "kawase", "smol", "hyper_exact_full", "hyper_exact_zc", "bnrc8_zc", "tbnrc8_zc", "bnrc4_zc", "tbnrc4_zc"]
        var results: [String: Double] = [:]

        for a in algos {
            for _ in 0..<8 {
                autoreleasepool {
                    frameCounter &+= 1
                    let cb = queue.makeCommandBuffer()!
                    _ = encodeAlgorithm(cb: cb, algo: a, sigma: currentSigma)
                    cb.commit(); cb.waitUntilCompleted()
                }
            }
            var times: [Double] = []
            for _ in 0..<35 {
                autoreleasepool {
                    frameCounter &+= 1
                    let cb = queue.makeCommandBuffer()!
                    _ = encodeAlgorithm(cb: cb, algo: a, sigma: currentSigma)
                    cb.commit(); cb.waitUntilCompleted()
                    times.append((cb.gpuEndTime - cb.gpuStartTime) * 1000.0)
                }
            }
            times.sort()
            results[a] = times[times.count / 2]
        }
        return results
    }
}

class MainFlutterWindow: NSWindow {
    var hyperEngine: HyperBlurEngine?

    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        self.contentViewController = flutterViewController
        self.setFrame(NSRect(x: 80, y: 80, width: 1440, height: 880), display: true)
        self.title = "HyperBlur Studio — Real-Time Metal Blur"

        RegisterGeneratedPlugins(registry: flutterViewController)

        let registrar = flutterViewController.registrar(forPlugin: "HyperBlurPlugin")
        let channel = FlutterMethodChannel(name: "com.hyperblur/engine", binaryMessenger: registrar.messenger)

        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else {
                result(FlutterError(code: "NO_WINDOW", message: "Window gone", details: nil))
                return
            }

            if call.method == "init" {
                if self.hyperEngine == nil {
                    let eng = HyperBlurEngine()
                    eng.textureRegistry = registrar.textures
                    eng.textureId = registrar.textures.register(eng)
                    self.hyperEngine = eng
                }
                let eng = self.hyperEngine!
                result([
                    "textureId": eng.textureId,
                    "gpuName": eng.device.name,
                    "procW": eng.procW,
                    "procH": eng.procH,
                    "dispW": eng.displayW,
                    "dispH": eng.displayH
                ])
                return
            }

            guard let eng = self.hyperEngine else {
                result(FlutterError(code: "NO_ENGINE", message: "Engine not initialized", details: nil))
                return
            }

            switch call.method {
            case "loadSceneImage":
                if let typed = call.arguments as? FlutterStandardTypedData {
                    let ok = eng.loadSceneImage(data: typed.data)
                    eng.hasValidScene = false
                    result(ok)
                } else {
                    result(false)
                }
            case "updateCardRect":
                if let cr = call.arguments as? [Double], cr.count == 4 {
                    eng.updateCardRectFast(SIMD4<Float>(Float(cr[0]), Float(cr[1]), Float(cr[2]), Float(cr[3])))
                }
                result(true)
            case "configure":
                if let args = call.arguments as? [String: Any] {
                    if let algo = args["algo"] as? String { eng.currentAlgo = algo }
                    if let s = args["sigma"] as? Double {
                        if abs(eng.currentSigma - Float(s)) > 0.05 { eng.mpsCountdown = 0 }
                        eng.currentSigma = Float(s)
                    }
                    if let sx = args["splitX"] as? Double { eng.currentSplitX = Float(sx) }
                    if let cm = args["compareMode"] as? Int { eng.currentCompareMode = Int32(cm) }
                    if let dm = args["displayMode"] as? Int { eng.currentDisplayMode = Int32(dm) }
                    if let sm = args["sceneMode"] as? Int {
                        if eng.currentSceneMode != Int32(sm) {
                            eng.resetTemporalHistory()
                            eng.hasValidScene = false
                        }
                        eng.currentSceneMode = Int32(sm)
                    }
                    if let va = args["viewportAspect"] as? Double { eng.viewportAspect = Float(va) }
                    if let cr = args["cardRect"] as? [Double], cr.count == 4 {
                        eng.cardRect = SIMD4<Float>(Float(cr[0]), Float(cr[1]), Float(cr[2]), Float(cr[3]))
                    }
                    if let dr = args["dockRect"] as? [Double], dr.count == 4 {
                        eng.dockRect = SIMD4<Float>(Float(dr[0]), Float(dr[1]), Float(dr[2]), Float(dr[3]))
                    }
                    if let anim = args["animate"] as? Bool { eng.isAnimating = anim }
                    if let w = args["procW"] as? Int, let h = args["procH"] as? Int, (w != eng.procW || h != eng.procH) {
                        eng.allocateProcessingTextures(w: w, h: h)
                    }
                }
                result(true)
            case "renderFrame":
                let dt = (call.arguments as? Double).map { Float($0) } ?? 0.016
                result(eng.renderFrameAsync(dt: dt))
            case "runBenchmark":
                result(eng.runSuiteBenchmark())
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        super.awakeFromNib()
    }
}
