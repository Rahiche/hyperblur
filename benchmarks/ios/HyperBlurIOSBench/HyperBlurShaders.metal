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
    int compareMode;
    int sparseMode;  // 0 = Exact, 3 = BN-RC8, 4 = BN-RC4
    int isZeroCopy;  // 1 = Sample coarseTex via 4-tap Cubic B-Spline directly
    int displayMode; // 0 = Liquid Glass Showcase, 1 = Full-Frame Split Comparator
    int sceneMode;   // 0 = Real Photo (Ken Burns), 1 = Animated Bokeh
    float viewportAspect;
    uint frameIdx;
    int temporalOn;  // 1 = Golden-ratio temporal rotation + variance-clamped adaptive EMA
    float taaAlpha;
    float taaGamma;
    float4 cardRect; // (x0, y0, x1, y1) normalized UV for gliding Liquid Glass Card
    float4 dockRect; // (x0, y0, x1, y1) normalized UV for optional secondary panel
};

constant sampler linSampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler linPixSampler(coord::pixel, address::clamp_to_edge, filter::linear);

inline float ign(float2 p) {
    return fract(52.9829189f * fract(0.06711056f * p.x + 0.00583715f * p.y));
}

// Cinematic Ken Burns slow zoom & pan over real photography into srcTex
kernel void gen_photo_scene(
    texture2d<half, access::sample> photoTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;
    float2 uv = (float2(gid) + 0.5f) / float2(p.width, p.height);

    float t = p.time;
    float zoom = 1.06f + 0.035f * sin(t * 0.25f);
    float2 pan = float2(0.025f * sin(t * 0.22f), 0.015f * cos(t * 0.18f));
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

// Fallback procedural scene if photo asset is missing
kernel void gen_live_scene(
    texture2d<half, access::write> outTex [[texture(0)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= p.width || gid.y >= p.height) return;

    float2 uv = float2(gid) / float2(p.width, p.height);
    float t = p.time;
    float aspect = float(p.width) / max(1.0f, float(p.height));

    float3 col = mix(float3(0.04, 0.06, 0.14), float3(0.18, 0.07, 0.26), uv.y);
    float aurora = 0.5 + 0.5 * sin(uv.x * 5.0 + t * 0.7 + sin(uv.y * 4.0 - t * 0.5));
    col += float3(0.08, 0.45, 0.58) * pow(aurora, 2.2) * (1.0 - uv.y * 0.45);
    float ribbon = exp(-pow((uv.y - (0.35 + 0.12 * sin(uv.x * 6.0 + t))), 2.0) * 45.0);
    col += float3(0.98, 0.28, 0.58) * ribbon * 0.90;

    float2 c1 = float2(0.24 + 0.08 * sin(t * 0.8), 0.32 + 0.06 * cos(t * 0.6));
    float2 c2 = float2(0.73 + 0.07 * cos(t * 0.7), 0.28 + 0.08 * sin(t * 0.9));
    float2 c3 = float2(0.52 + 0.09 * sin(t * 0.5 + 1.5), 0.66 + 0.06 * cos(t * 0.8));

    float d1 = length((uv - c1) * float2(aspect, 1.0));
    float d2 = length((uv - c2) * float2(aspect, 1.0));
    float d3 = length((uv - c3) * float2(aspect, 1.0));

    if (d1 < 0.078) col = mix(col, float3(1.0, 0.88, 0.38), smoothstep(0.078, 0.070, d1));
    if (d2 < 0.065) col = mix(col, float3(0.22, 0.95, 1.0), smoothstep(0.065, 0.057, d2));
    if (d3 < 0.095) col = mix(col, float3(1.0, 0.25, 0.55), smoothstep(0.095, 0.086, d3));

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

// Upsampler with exact ceil(W/S), ceil(H/S) UV mapping
kernel void cubic_bspline_upsample(
    texture2d<half, access::sample> inTex [[texture(0)]],
    texture2d<half, access::write> outTex [[texture(1)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint ow = outTex.get_width(), oh = outTex.get_height();
    if (gid.x >= ow || gid.y >= oh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(ow, oh);
    float2 cwch = float2(inTex.get_width(), inTex.get_height());
    float2 uvExact = (uv * float2(p.width, p.height)) / (cwch * float(max(1, p.scale)));
    outTex.write(sample_cubic_bspline_4tap(inTex, clamp(uvExact, 0.0f, 1.0f), cwch), gid);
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

// Exact ceil(W/S), ceil(H/S) UV mapping for Zero-Copy 4-tap Cubic B-Spline sampling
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
    if (rect.z <= rect.x || rect.w <= rect.y) {
        return baseCol;
    }

    float2 center = 0.5f * (rect.xy + rect.zw);
    float2 halfSz = 0.5f * (rect.zw - rect.xy);
    float2 pAspect = (uv - center) * float2(aspect, 1.0f);
    float2 hAspect = halfSz * float2(aspect, 1.0f);
    float sd = sdRoundedBox(pAspect, hAspect, cornerR);

    if (sd > 0.0f) {
        float2 shP = (uv - (center + float2(0.0f, 0.012f))) * float2(aspect, 1.0f);
        float shSd = sdRoundedBox(shP, hAspect, cornerR);
        float shadow = exp(-max(shSd, 0.0f) * 34.0f) * 0.48f;
        return baseCol * (1.0f - shadow);
    }

    float edgeDist = clamp(-sd / 0.032f, 0.0f, 1.0f);
    float bevel = pow(1.0f - edgeDist, 2.2f);
    float2 dir = normalize(pAspect + float2(1e-5f));
    float2 refractOff = -dir * bevel * float2(0.014f / aspect, 0.014f);

    float2 uvR = clamp(uv + refractOff * 1.24f, 0.001f, 0.999f);
    float2 uvG = clamp(uv + refractOff * 1.00f, 0.001f, 0.999f);
    float2 uvB = clamp(uv + refractOff * 0.78f, 0.001f, 0.999f);

    half4 sR = sampleActiveBlur(algoFullTex, algoCoarseTex, uvR, p);
    half4 sG = sampleActiveBlur(algoFullTex, algoCoarseTex, uvG, p);
    half4 sB = sampleActiveBlur(algoFullTex, algoCoarseTex, uvB, p);
    float3 glassRgb = float3(sR.r, sG.g, sB.b);

    glassRgb = applyVibrancy(glassRgb, 1.35f);
    float topGrad = clamp(1.0f - (uv.y - rect.y) / max(0.001f, rect.w - rect.y), 0.0f, 1.0f);
    glassRgb = mix(glassRgb, float3(0.95f, 0.98f, 1.0f), 0.09f + 0.11f * topGrad);

    float rim = smoothstep(-0.0055f, -0.0005f, sd);
    float topLight = clamp(0.45f + 0.55f * (-dir.y * 0.8f - dir.x * 0.4f), 0.25f, 1.0f);
    glassRgb += float3(0.92f, 0.97f, 1.0f) * rim * 0.62f * topLight;
    glassRgb += float3(0.32f, 0.85f, 1.0f) * bevel * 0.14f;

    float aa = smoothstep(0.0f, -0.0022f, sd);
    return mix(baseCol, clamp(glassRgb, 0.0f, 1.0f), aa);
}

// Final Display Compositor directly into MTKView drawable texture
kernel void compose_split_display(
    texture2d<half, access::sample> sharpTex [[texture(0)]],
    texture2d<half, access::sample> algoFullTex [[texture(1)]],
    texture2d<half, access::sample> algoCoarseTex [[texture(2)]],
    texture2d<half, access::write> outDisplay [[texture(3)]],
    constant Params& p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    uint dw = outDisplay.get_width(), dh = outDisplay.get_height();
    if (gid.x >= dw || gid.y >= dh) return;
    float2 uv = (float2(gid) + 0.5f) / float2(dw, dh);

    float3 col = float3(sharpTex.sample(linSampler, uv).rgb);
    float aspect = max(0.25f, p.viewportAspect);
    col = shadeLiquidGlassPanel(col, uv, p.dockRect, 0.028f, aspect, algoFullTex, algoCoarseTex, p);
    col = shadeLiquidGlassPanel(col, uv, p.cardRect, 0.036f, aspect, algoFullTex, algoCoarseTex, p);
    outDisplay.write(half4(half3(col), 1.0h), gid);
}
