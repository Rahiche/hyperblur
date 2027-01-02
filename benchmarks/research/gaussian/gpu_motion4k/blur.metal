// Compile the actual benchmark kernels into this library for direct A/B tests.
#include "../../../metal/phase_study.metal"
#include "../../../weave/architecture/tiles.metal"
#include "../../../weave/impeller/pass.metal"

constexpr sampler pix(coord::pixel, address::clamp_to_edge, filter::linear);
#define PAIR                                                                                            \
    texture2d<float> a [[texture(0)]], texture2d<half, access::write> b [[texture(1)]],                 \
        uint2 p [[thread_position_in_grid]]
#define at(...) a.sample(pix, __VA_ARGS__)

// Each 2x2 footprint has its own hardware bilinear sample. Guards are
// sampled outside the source, so they replicate a pixel, not a box mean.
template <int N, int G> inline float4 box(texture2d<float> a, uint2 p) {
    float2 u = (float2(p) - G) * N + 1;
    float4 v = 0;
#pragma clang loop unroll(full)
    for (int j = 0; j < N; j += 2)
        for (int i = 0; i < N; i += 2)
            v += at(u + float2(i, j));
    return v * (4.f / (N * N));
}
kernel void box4(PAIR) { b.write(half4(box<4, 4>(a, p)), p); }
kernel void box8(PAIR) { b.write(half4(box<8, 4>(a, p)), p); }
kernel void box16(PAIR) { b.write(half4(box<16, 2>(a, p)), p); }

// The 32x32 kernel from architecture/tiles.metal with only the guard
// offset changed, since the source does not already have a 32px border.
kernel void live(texture2d<float> src [[texture(0)]], texture2d<half, access::write> grid [[texture(1)]],
                 uint2 cell [[threadgroup_position_in_grid]],
                 ushort lane [[thread_index_in_simdgroup]]) {
    float2 p = float2(cell * 32 + uint2(2 * (lane % 16) + 1, 2 * (lane / 16) + 1)) - 32;
    float4 sum = 0;
    for (uint y = 0; y < 8; y++)
        sum += src.sample(pix, p + float2(0, 4 * y));
    sum = simd_sum(sum);
    if (lane == 0)
        grid.write(half4(sum / 256.f), cell);
}
kernel void tent4(PAIR) {
    constexpr float d[4] = {-.75f, 1.083333333f, 2.916666667f, 4.75f};
    constexpr float w[4] = {.125f, .375f, .375f, .125f};
    float2 u = (float2(p) - 4) * 4;
    float4 v = 0;
    for (int j = 0; j < 4; j++)
        for (int i = 0; i < 4; i++)
            v += w[i] * w[j] * at(u + float2(d[i], d[j]));
    b.write(half4(v), p);
}
// Three 4-wide boxes convolved on the quarter grid. Paired [1,3,6,10,
// 12,12,10,6,3,1]/64 coefficients, stride 4. See motion4k/cascade.cpp.
kernel void project16(PAIR) {
    constexpr float d[5] = {-1.75f, .125f, 2, 3.875f, 5.75f};
    constexpr float w[5] = {.0625f, .25f, .375f, .25f, .0625f};
    float2 u = (float2(p) - 2) * 4 + 4;
    float4 v = 0;
    for (int j = 0; j < 5; j++)
        for (int i = 0; i < 5; i++)
            v += w[i] * w[j] * at(u + float2(d[i], d[j]));
    b.write(half4(v), p);
}
kernel void project8(PAIR) {
    float2 u = (float2(p) - 2) * 2 + 4.25f;
    b.write(half4(.25f * (at(u) + at(u + float2(1.5, 0)) + at(u + float2(0, 1.5)) + at(u + 1.5f))), p);
}

struct Taps {
    int n;
    float scale;
    float2 weights[96];
};
template <bool X> inline float4 blurAxis(texture2d<float> a, uint2 p, constant Taps &f) {
    int i = X ? p.x : p.y;
    int k = (i - 1) * (f.scale == 1 ? 2 : 1);
    int base = (k >> 1) + 2;
    float4 v = 0;
    constant float2 *row = f.weights + 48 * (k & 1);
    for (int j = 0; j < f.n; j++) {
        float2 q = row[j];
        float2 xy = X ? float2(base + q.x, p.y + .5f) : float2(p.x + .5f, base + q.x);
        v += q.y * at(xy);
    }
    return v;
}
kernel void alongX(PAIR, constant Taps &f [[buffer(0)]]) { b.write(half4(blurAxis<true>(a, p, f)), p); }
kernel void alongY(PAIR, constant Taps &f [[buffer(0)]]) { b.write(half4(blurAxis<false>(a, p, f)), p); }
kernel void finish(PAIR, constant float2 &t [[buffer(0)]]) {
    b.write(half4(at(t.y + (float2(p) + .5f) * t.x)), p);
}
fragment half4 displayGrid(float4 pos [[position]], texture2d<half> knots [[texture(0)]],
                           constant float2 &t [[buffer(0)]]) {
    return knots.sample(pix, pos.xy * t.x + t.y);
}

// One SIMD group covers a 32x32 tile, partitioned into 8/16/32px cells.
// Each lane gathers a 4x8 footprint. Keep adjacent lanes spatially local.
template <int N, int G, int sparse>
inline void reduceCells(texture2d<half> src, texture2d<half, access::write> dest, uint2 cell,
                        ushort lane) {
    constexpr int L = N * N / 32;
    uint2 tile = cell * (32 / N) + uint2((lane / L) % (32 / N), (lane / L) / (32 / N));
    ushort k = lane % L;
    uint2 local = uint2(k % (N / 4), k / (N / 4)) * uint2(4, 8);
    int2 xy = (int2(tile) - G) * N + int2(local);
    float2 uv = float2(xy) + 1;
    half4 v = 0;
    if (sparse == 0) {
        for (int y = 0; y < 8; y += 2)
            v += src.sample(pix, uv + float2(0, y)) + src.sample(pix, uv + float2(2, y));
    } else {
        // Experimental stratified coverage control. Subselect one diagonal
        // of 4x4 or 8x8 squares per 2x2 block. Measure aliasing explicitly.
        constexpr uint S = sparse;
        uint2 q = uint2(max(xy, 0)) / (2 * S);
        uint m = (q.x * 1597334677u) ^ (q.y * 3812015801u);
        m = (m ^ (m >> 16)) * 2246822519u;
        uint bit = m >> 31;
        if (sparse == 8) {
            uv.x += float(8 * int(((local.y / 8) & 1) ^ bit) - int(local.x & 8));
            for (int y = 0; y < 4; y += 2)
                v += src.sample(pix, uv + float2(0, y + (local.x & 8) / 2)) +
                     src.sample(pix, uv + float2(2, y + (local.x & 8) / 2));
        } else {
            uv.y += 4 * (((local.x / 4) ^ bit) & 1u);
            v = src.sample(pix, uv) + src.sample(pix, uv + float2(2, 0)) +
                src.sample(pix, uv + float2(0, 2)) + src.sample(pix, uv + 2);
        }
    }
    float4 sum = float4(v) * (sparse ? 1.f / (4 * L) : 1.f / (8 * L));
    if (L == 32)
        sum = simd_sum(sum);
    else
        for (int j = 1; j < L; j *= 2)
            sum += simd_shuffle_xor(sum, ushort(j));
    if (!k && all(tile < uint2(dest.get_width(), dest.get_height())))
        dest.write(half4(sum), tile);
}
#define CELL(NAME, N, G, S)                                                                             \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dest [[texture(1)]],         \
        uint2 cell [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        reduceCells<N, G, S>(src, dest, cell, lane);                                                    \
    }
CELL(group8, 8, 4, 0)
CELL(group16, 16, 2, 0)
CELL(group32, 32, 1, 0)
CELL(skip4, 32, 1, 4)
CELL(skip8, 32, 1, 8)

// A centered 32px grid after 8px pre-averaging. Use a quadratic B-spline
// reduction for linear reproduction before subsampling. The 32px knots
// below use the same edge convention as Weave, with this extra guard.
kernel void project32(PAIR) {
    constexpr float d[5] = {-1.75f, .125f, 2, 3.875f, 5.75f};
    constexpr float w[5] = {.0625f, .25f, .375f, .25f, .0625f};
    float2 u = (float2(p) - 2) * 4 + 4;
    float4 v = 0;
    for (int j = 0; j < 5; j++)
        for (int i = 0; i < 5; i++)
            v += w[i] * w[j] * at(u + float2(d[i], d[j]));
    b.write(half4(v), p);
}

// One group per tile, writing its four bilinear contributions at adjacent
// texels. Sample at the center of each disjoint 2x2 footprint. Reconcile
// contributions to a shared corner in the next dispatch with ONE bilerp.
template <int N, int T, int thin = 0>
inline void distribute(texture2d<half> src, texture2d<half, access::write> dst, uint2 tile,
                       ushort lane) {
    constexpr int H = N * N / (32 * T);
    uint2 xy = uint2(lane % (N / T) * T, lane / (N / T) * H);
    // Retain the outer or inner 8x8 pair in each row and column of
    // subtiles. The +/- choice preserves both marginal first moments.
    // Each lane now handles a 4x4 area, still with complete 2x2 samples.
    if (thin) {
        uint2 c = tile - 1;
        uint hash = (c.x * 1597334677u) ^ (c.y * 3812015801u);
        hash = (hash ^ (hash >> 16)) * 2246822519u;
        uint sign = thin == 1   ? (c.x ^ c.y) & 1u
                    : thin == 2 ? hash >> 31
                                : ((c.x ^ c.y) & 1u) ^ ((hash >> 30) == 0);
        uint j = lane / 4, i = lane % 4;
        uint left = ((j >> 1) ^ (j >> 2) ^ sign) & 1u;
        uint block = (i >= 2 ? 3 - left : left);
        xy = uint2(block * 8 + (i % 2) * 4, j * 4);
    }
    float2 uv = (float2(tile) - 1) * N + float2(xy) + 1;
    float4 m00 = 0, m10 = 0, m01 = 0, m11 = 0;
    for (int y = 0; y < (thin ? 4 : H); y += 2) {
        float4 a = 0, b = 0;
        for (int x = 0; x < T; x += 2) {
            float4 p = float4(src.sample(pix, uv + float2(x, y)));
            a += p;
            b += p * ((xy.x + x + 1.f) / N);
        }
        float f = (xy.y + y + 1.f) / N;
        m00 += a;
        m10 += b;
        m01 += a * f;
        m11 += b * f;
    }
    float4 all = simd_sum(m00) * ((thin ? 32.f : 16.f) / (N * N));
    float4 right = simd_sum(m10) * ((thin ? 32.f : 16.f) / (N * N));
    float4 down = simd_sum(m01) * ((thin ? 32.f : 16.f) / (N * N));
    float4 both = simd_sum(m11) * ((thin ? 32.f : 16.f) / (N * N));
    if (!lane) {
        dst.write(half4(all - right - down + both), 2 * tile);
        dst.write(half4(right - both), 2 * tile + uint2(1, 0));
        dst.write(half4(down - both), 2 * tile + uint2(0, 1));
        dst.write(half4(both), 2 * tile + 1);
    }
}
#define SPLAT(NAME, N, T)                                                                               \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        distribute<N, T>(src, dst, tile, lane);                                                         \
    }
SPLAT(splat16, 16, 4)
SPLAT(splat32, 32, 4)
SPLAT(splat32b, 32, 8)
kernel void reconcile(PAIR) {
    // Index 1 = corner on the source origin. Use a half sum on the outer
    // edge of the contribution array, which contains a replicated tile.
    float2 u = float2(p) * 2;
    b.write(half4(at(u)), p);
}

// Separable reconstruction from tile corners, optionally to a denser field.
template <bool X> inline float4 cornerAxis(texture2d<float> a, uint2 p, constant Taps &f) {
    int i = X ? p.x : p.y;
    int k = f.scale == 1 ? 2 * i : i;
    int base = (k >> 1) + 1;
    float4 v = 0;
    constant float2 *row = f.weights + 48 * (k & 1);
    for (int j = 0; j < f.n; j++) {
        float2 q = row[j];
        float2 xy = X ? float2(base + q.x, p.y + .5f) : float2(p.x + .5f, base + q.x);
        v += q.y * at(xy);
    }
    return v;
}
kernel void cornerX(PAIR, constant Taps &f [[buffer(0)]]) {
    b.write(half4(cornerAxis<true>(a, p, f)), p);
}
kernel void cornerY(PAIR, constant Taps &f [[buffer(0)]]) {
    b.write(half4(cornerAxis<false>(a, p, f)), p);
}
CELL(padded16, 16, 4, 0)

#define THIN(NAME, I)                                                                                   \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        distribute<32, 4, I>(src, dst, tile, lane);                                                     \
    }
THIN(splatAlt, 1)
THIN(splatHash, 2)
THIN(splatMix, 3)

// Feed the existing weighted Weave tile kernel a fresh unpadded viewport.
fragment Pixel paintRaw(float4 pos [[position]], texture2d<half, access::read> src [[texture(0)]]) {
    uint2 last(src.get_width() - 1, src.get_height() - 1);
    return {src.read(min(uint2(pos.xy), last))};
}

// Reconcile and convolve directly. A sample at an even pixel coordinate
// gathers the four neighboring contributions without an intermediate grid.
struct Kernel1D {
    int radius;
    int stride;
    float weights[64];
};
kernel void fuseX(PAIR, constant Kernel1D &f [[buffer(0)]]) {
    int k = int(p.x) * f.stride;
    float2 uv = float2(2 + (k & ~1), p.y * 2);
    float4 sum = 0;
    for (int j = -f.radius; j <= f.radius; j++)
        sum += at(uv + float2(2 * j, 0)) * f.weights[32 * (k & 1) + j + f.radius];
    b.write(half4(sum), p);
}

// Vary SIMD-group packing and precision. A stripe option retains exact
// horizontal moments and evaluates vertical weights at four-pixel centers.
template <int P, int Y, int Mode>
inline void packed(texture2d<half> src, texture2d<half, access::write> dst, uint2 pos, ushort lane,
                   ushort group) {
    uint2 tile = uint2(pos.x * P + group % P, pos.y * Y + group / P);
    if (any(tile * 2 >= uint2(dst.get_width(), dst.get_height())))
        return;
    ushort2 xy = ushort2(lane % 8 * 4, lane / 8 * 8);
    float2 uv = (float2(tile) - 1) * 32 + float2(xy) + 1;
    float4 m = 0, r = 0, d = 0, rd = 0;
    for (ushort y = 0; y < 8; y += 2) {
        half4 a = src.sample(pix, uv + float2(0, y));
        half4 b = src.sample(pix, uv + float2(2, y));
        float4 c = float4(a) + float4(b);
        float4 x = c * (xy.x + 1.f) + float4(b) * 2;
        float t = xy.y + (Mode == 1 ? float((y & 4) + 2) : y + 1.f);
        m += c;
        r += x;
        d += c * t;
        if (Mode != 2)
            rd += x * t;
    }
    float4 v = simd_sum(m) / 64.f;
    float4 h = simd_sum(r) / 2048.f;
    float4 w = simd_sum(d) / 2048.f;
    float4 z = Mode == 2 ? .5f * (h + w) - .25f * v : simd_sum(rd) / 65536.f;
    if (!lane) {
        dst.write(half4(v - h - w + z), 2 * tile);
        dst.write(half4(h - z), 2 * tile + uint2(1, 0));
        dst.write(half4(w - z), 2 * tile + uint2(0, 1));
        dst.write(half4(z), 2 * tile + 1);
    }
}
#define PACK(NAME, X, Y, MODE)                                                                          \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 pos [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]],          \
        ushort group [[simdgroup_index_in_threadgroup]]) {                                              \
        packed<X, Y, MODE>(src, dst, pos, lane, group);                                                 \
    }
PACK(splatP1, 1, 1, 0)
PACK(splatP2, 2, 2, 0)
PACK(splatP4, 4, 2, 0)
PACK(splatP8, 8, 1, 0)
PACK(splatR, 2, 2, 1)
PACK(splatM, 2, 2, 2)

// Exploratory adaptive sampling. Survey one 8x8 square in each row and
// column. On contrast, read the other three sets as well. This cannot
// detect arbitrary content hidden entirely between the survey footprints.
template <int Limit, int Probe>
inline void adaptive(texture2d<half> src, texture2d<half, access::write> dst, uint2 tile, ushort lane) {
    uint hash = (tile.x * 1597334677u) ^ (tile.y * 3812015801u);
    hash = (hash ^ (hash >> 16)) * 2246822519u;
    uint r = lane / 8, col = ((r * 2 + r / 2) ^ (hash >> 30)) & 3;
    uint2 q = uint2(col * 8 + (lane % 4) * 2, r * 8 + ((lane / 4) & 1) * 4);
    float2 u = (float2(tile) - 1) * 32 + float2(q) + 1;
    half4 a = src.sample(pix, u);
    half4 b = src.sample(pix, u + float2(0, 2));
    half3 lo = min(a.xyz, b.xyz), hi = max(a.xyz, b.xyz);
    if (Probe) {
        // Cover all 16 blocks with a small diagnostic as a control.
        uint2 pos = uint2(lane % 4, lane / 4 % 4) * 8 + uint2(lane / 16 * 4 + 1);
        half3 probe = src.sample(pix, (float2(tile) - 1) * 32 + float2(pos)).xyz;
        lo = min(lo, probe);
        hi = max(hi, probe);
    }
    bool expand = any(simd_max(hi) - simd_min(lo) > half(Limit / 255.f));
    float4 sum = float4(a) + float4(b);
    float4 h = sum * (q.x + 1.f);
    float4 v = sum * (q.y + 1.f) + float4(b) * 2;
    float4 hv = v * (q.x + 1.f);
    if (expand) {
        for (uint k = 1; k < 4; k++) {
            float x = 8.f * float(col ^ k) + (lane % 4) * 2 + 1.f;
            float2 p = u + float2(x - q.x - 1, 0);
            float4 y = float4(src.sample(pix, p + float2(0, 2)));
            float4 z = float4(src.sample(pix, p)) + y;
            sum += z;
            h += z * x;
            float4 j = z * (q.y + 1.f) + y * 2;
            v += j;
            hv += j * x;
        }
    }
    float scale = expand ? 1.f / 64 : 1.f / 16;
    float4 all = simd_sum(sum) * scale;
    float4 right = simd_sum(h) * (scale / 32);
    float4 down = simd_sum(v) * (scale / 32);
    float4 both = simd_sum(hv) * (scale / 1024);
    if (!expand)
        both = 0.5f * (right + down) - 0.25f * all;
    if (!lane) {
        dst.write(half4(all - right - down + both), 2 * tile);
        dst.write(half4(right - both), 2 * tile + uint2(1, 0));
        dst.write(half4(down - both), 2 * tile + uint2(0, 1));
        dst.write(half4(both), 2 * tile + 1);
    }
}
#define ADAPT(NAME, L, P)                                                                               \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        adaptive<L, P>(src, dst, tile, lane);                                                           \
    }
ADAPT(splatA8, 8, 0)
ADAPT(splatA32, 32, 0)
ADAPT(splatA64, 64, 0)
ADAPT(splatA128, 128, 0)
ADAPT(splatA255, 255, 0)
ADAPT(splatProbe, 32, 1)

// Weave Live at alternate supported widths. Parameters computed using
// the same moment fit as lib/weave.dart. At sigma 64 use corners() itself.
kernel void liveWidth(PAIR, constant float *f [[buffer(0)]]) {
    float x = f[0], y = f[1], z = f[2], u = f[3], v = f[4], w = f[5];
    float2 t = float2(p) + 1;
    float4 c = (u * u - w * (v + w)) * quartet(a, t, x, x) +
               u * v * (quartet(a, t, x, y) + quartet(a, t, y, x)) + v * (v + w) * quartet(a, t, y, y) +
               .5f * w * (quartet(a, t, x, z) + quartet(a, t, z, x));
    b.write(half4(c), p);
}

// Exact pixel-center moments. Compare individual reads against grouping
// four pixels with a channel gather. Outer tiles also replicate the edge.
template <int mode>
inline void exactMoments(texture2d<half> src, texture2d<half, access::write> dst, uint2 tile,
                         ushort lane) {
    constexpr sampler nearest(coord::pixel, address::clamp_to_edge, filter::nearest);
    constexpr sampler quad(coord::normalized, address::clamp_to_edge, filter::nearest);
    uint2 xy = uint2((lane % 8) * 4, (lane / 8) * 8);
    float2 uv = (float2(tile) - 1) * 32 + float2(xy);
    float2 inv = 1.f / float2(src.get_width(), src.get_height());
    float4 m = 0, h = 0, d = 0, hd = 0;
    if (mode == 0) {
        for (int y = 0; y < 8; y++) {
            float4 v = 0, r = 0;
            for (int x = 0; x < 4; x++) {
                float4 a = float4(src.sample(nearest, uv + float2(x + .5f, y + .5f)));
                v += a;
                r += a * (xy.x + x + .5f);
            }
            float t = xy.y + y + .5f;
            m += v;
            h += r;
            d += v * t;
            hd += r * t;
        }
    } else {
        for (int y = 0; y < 8; y += 2)
            for (int x = 0; x < 4; x += 2) {
                float2 pos = (uv + float2(x + 1, y + 1)) * inv;
                half4 r = src.gather(quad, pos, int2(0), component::x);
                half4 g = src.gather(quad, pos, int2(0), component::y);
                half4 b = src.gather(quad, pos, int2(0), component::z);
                // xyzw are bottom left, bottom right, top right, top left.
                float4 a = float4(r.w, g.w, b.w, 1);
                float4 c = float4(r.z, g.z, b.z, 1);
                float4 e = float4(r.x, g.x, b.x, 1);
                float4 f = float4(r.y, g.y, b.y, 1);
                float4 v = a + c + e + f;
                float4 j = v * (xy.x + x + .5f) + c + f;
                float t = xy.y + y + .5f;
                m += v;
                h += j;
                d += v * t + e + f;
                hd += j * t + (e + f) * (xy.x + x + .5f) + f;
            }
    }
    float4 a = simd_sum(m) / 256.f;
    float4 b = simd_sum(h) / 8192.f;
    float4 c = simd_sum(d) / 8192.f;
    float4 e = simd_sum(hd) / 262144.f;
    if (!lane) {
        dst.write(half4(a - b - c + e), 2 * tile);
        dst.write(half4(b - e), 2 * tile + uint2(1, 0));
        dst.write(half4(c - e), 2 * tile + uint2(0, 1));
        dst.write(half4(e), 2 * tile + 1);
    }
}
#define EXACT(NAME, I)                                                                                  \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        exactMoments<I>(src, dst, tile, lane);                                                          \
    }
EXACT(splatAll, 0)
EXACT(splatQuad, 1)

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
#define DERIV(NAME, I)                                                                                  \
    kernel void NAME(                                                                                   \
        texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],          \
        uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {       \
        derivatives<I>(src, dst, tile, lane);                                                           \
    }
DERIV(splatTwo, true)
DERIV(splatThree, false)

kernel void splat16Two(texture2d<half> src [[texture(0)]],
                       texture2d<half, access::write> dst [[texture(1)]],
                       uint2 tile [[threadgroup_position_in_grid]],
                       ushort lane [[thread_index_in_simdgroup]]) {
    derivatives<true, 16>(src, dst, tile, lane);
}
kernel void splat16Three(texture2d<half> src [[texture(0)]], texture2d<half, access::write> dst [[texture(1)]],
                         uint2 tile [[threadgroup_position_in_grid]], ushort lane [[thread_index_in_simdgroup]]) {
    derivatives<false, 16>(src, dst, tile, lane);
}
