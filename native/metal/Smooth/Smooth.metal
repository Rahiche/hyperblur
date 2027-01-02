#include <metal_stdlib>
using namespace metal;

constexpr sampler pix(coord::pixel, address::clamp_to_edge, filter::linear);

// One 32-lane group owns a complete tile, including a one-tile halo around
// the image. Clamp the original samples so the halo preserves actual edges.
// Two or three filtered samples per 2x2 cell. In the two-read version
// alternate the derivative direction and double its contribution. The
// three-read version measures both first moments in every footprint.
// Both omit the local mixed term within a 2x2 cell.
template <bool stagger, int N = 32>
inline void derivatives(texture2d<half> src, texture2d<half, access::write> dst, uint2 tile,
                        ushort lane) {
    constexpr int H = N * N / 128;
    uint2 xy = uint2((lane % (N / 4)) * 4, (lane / (N / 4)) * H);
    float2 uv = (float2(tile) - 1) * N + float2(xy) + 1;
    float4 m = 0, h = 0, d = 0, hd = 0;
#pragma clang loop unroll(full)
    for (int y = 0; y < H; y += 2) {
#pragma clang loop unroll(full)
        for (int x = 0; x < 4; x += 2) {
            float2 p = uv + float2(x, y);
            bool flip = stagger && ((x ^ y ^ xy.y) & 2);
            float2 u = flip ? float2(0, .5f) : float2(.5f, 0);
            float4 a = float4(src.sample(pix, p - u));
            float4 b = float4(src.sample(pix, p + u));
            float4 v = a + b;
            float4 dx = flip ? float4(0) : (b - a) * (stagger ? 1.f : .5f);
            float4 dy = stagger ? (flip ? b - a : float4(0))
                                : float4(src.sample(pix, p + float2(0, .5f))) - v * .5f;
            float X = xy.x + x + 1.f, Y = xy.y + y + 1.f;
            float4 j = v * X + dx;
            m += v;
            h += j;
            d += v * Y + dy;
            hd += j * Y + dy * X;
        }
    }
    constexpr float norm = N * N / 8.f;
    float4 a = simd_sum(m) / norm;
    float4 b = simd_sum(h) / (norm * N);
    float4 c = simd_sum(d) / (norm * N);
    float4 e = simd_sum(hd) / (norm * N * N);
    if (!lane) {
        dst.write(half4(a - b - c + e), 2 * tile);
        dst.write(half4(b - e), 2 * tile + uint2(1, 0));
        dst.write(half4(c - e), 2 * tile + uint2(0, 1));
        dst.write(half4(e), 2 * tile + 1);
    }
}

kernel void hbSmooth32(texture2d<half> src [[texture(0)]],
                       texture2d<half, access::write> dst [[texture(1)]],
                       uint2 tile [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]]) {
    derivatives<true, 32>(src, dst, tile, lane);
}

kernel void hbSmooth16(texture2d<half> src [[texture(0)]],
                       texture2d<half, access::write> dst [[texture(1)]],
                       uint2 tile [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]]) {
    derivatives<false, 16>(src, dst, tile, lane);
}

// Adjacent tiles stored their contributions to the shared corner together.
// The factor of four in the tile normalization cancels this bilinear mean.
kernel void hbSmoothJoin(texture2d<float> src [[texture(0)]],
                         texture2d<half, access::write> dst [[texture(1)]],
                         uint2 p [[thread_position_in_grid]]) {
    dst.write(half4(src.sample(pix, float2(p) * 2)), p);
}

// The paired offsets and weights form two consecutive rows. Alternate
// between centers on the original grid and centers half a tile away.
template <bool X>
inline half4 interpolateAxis(texture2d<float> src, uint2 p, constant float2 *taps, int count) {
    int i = X ? p.x : p.y;
    int base = (i >> 1) + 1;
    constant float2 *row = taps + count * (i & 1);
    float4 value = 0;
    for (int j = 0; j < count; j++) {
        float2 q = row[j];
        float2 xy = X ? float2(base + q.x, p.y + .5f) : float2(p.x + .5f, base + q.x);
        value += q.y * src.sample(pix, xy);
    }
    return half4(value);
}

kernel void hbSmoothX(texture2d<float> src [[texture(0)]],
                      texture2d<half, access::write> dst [[texture(1)]],
                      constant float2 *taps [[buffer(0)]], constant int &count [[buffer(1)]],
                      uint2 p [[thread_position_in_grid]]) {
    dst.write(interpolateAxis<true>(src, p, taps, count), p);
}

kernel void hbSmoothY(texture2d<float> src [[texture(0)]],
                      texture2d<half, access::write> dst [[texture(1)]],
                      constant float2 *taps [[buffer(0)]], constant int &count [[buffer(1)]],
                      uint2 p [[thread_position_in_grid]]) {
    dst.write(interpolateAxis<false>(src, p, taps, count), p);
}

vertex float4 hbSmoothCover(uint v [[vertex_id]]) {
    return float4(v == 1 ? 3.f : -1.f, v == 2 ? 3.f : -1.f, 0, 1);
}

fragment half4 hbSmoothExpand(float4 pos [[position]], texture2d<half> knots [[texture(0)]],
                              constant float &inverseStep [[buffer(0)]]) {
    return knots.sample(pix, pos.xy * inverseStep + .5f);
}
