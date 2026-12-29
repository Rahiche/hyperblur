package com.hyperblur.bench

import android.opengl.GLES31
import android.util.Log

object HyperBlurShaders {
    const val TAG = "HYPERBLUR_ANDROID_BENCH"

    // =========================================================================
    // 1. Compute Blit / Resize (loads photo into 1080p / 4K immutable RGBA8)
    // =========================================================================
    const val BLIT_RESIZE_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uOutSize;
uniform vec2 uPanOffset;
uniform float uZoom;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uOutSize.x || gid.y >= uOutSize.y) return;
    vec2 uv = (vec2(gid) + 0.5) / vec2(uOutSize);
    vec2 suv = (uv - 0.5) / uZoom + 0.5 + uPanOffset;
    vec4 c = textureLod(uInTex, clamp(suv, vec2(0.001), vec2(0.999)), 0.0);
    imageStore(uOutImg, gid, vec4(c.rgb, 1.0));
}
"""

    // =========================================================================
    // 2. Algorithm (a): Raw Copy (Memory Bandwidth Ceiling)
    // =========================================================================
    const val RAW_COPY_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(rgba8, binding = 0) readonly uniform highp image2D uInImg;
layout(rgba8, binding = 1) writeonly uniform highp image2D uOutImg;

uniform ivec2 uSize;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uSize.x || gid.y >= uSize.y) return;
    vec4 c = imageLoad(uInImg, gid);
    imageStore(uOutImg, gid, c);
}
"""

    // =========================================================================
    // 3. Algorithm (b): Separable Hardware-Bilinear Gaussian (H & V)
    //    Also reused for Smol Gaussian H/V residual blur on the coarse grid.
    // =========================================================================
    const val BILINEAR_GAUSSIAN_H_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

layout(std430, binding = 0) readonly buffer TapBuffer {
    vec2 taps[];
} uTapBuf;

uniform ivec2 uSize;
uniform vec2 uInvSize;
uniform int uNumPairs;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uSize.x || gid.y >= uSize.y) return;
    vec2 center = (vec2(gid) + 0.5) * uInvSize;
    vec4 sum = textureLod(uInTex, center, 0.0) * uTapBuf.taps[0].x;
    for (int i = 1; i <= uNumPairs; ++i) {
        vec2 off = vec2(uTapBuf.taps[i].y * uInvSize.x, 0.0);
        sum += (textureLod(uInTex, center + off, 0.0) +
                textureLod(uInTex, center - off, 0.0)) * uTapBuf.taps[i].x;
    }
    imageStore(uOutImg, gid, vec4(clamp(sum.rgb, 0.0, 1.0), 1.0));
}
"""

    const val BILINEAR_GAUSSIAN_V_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

layout(std430, binding = 0) readonly buffer TapBuffer {
    vec2 taps[];
} uTapBuf;

uniform ivec2 uSize;
uniform vec2 uInvSize;
uniform int uNumPairs;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uSize.x || gid.y >= uSize.y) return;
    vec2 center = (vec2(gid) + 0.5) * uInvSize;
    vec4 sum = textureLod(uInTex, center, 0.0) * uTapBuf.taps[0].x;
    for (int i = 1; i <= uNumPairs; ++i) {
        vec2 off = vec2(0.0, uTapBuf.taps[i].y * uInvSize.y);
        sum += (textureLod(uInTex, center + off, 0.0) +
                textureLod(uInTex, center - off, 0.0)) * uTapBuf.taps[i].x;
    }
    imageStore(uOutImg, gid, vec4(clamp(sum.rgb, 0.0, 1.0), 1.0));
}
"""

    // =========================================================================
    // 4. Algorithm (c): Dual Kawase (Downsample & Upsample Pyramid)
    // =========================================================================
    const val KAWASE_DOWN_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uOutSize;
uniform vec2 uHalfPixel;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uOutSize.x || gid.y >= uOutSize.y) return;
    vec2 uv = (vec2(gid) + 0.5) / vec2(uOutSize);
    vec2 hp = uHalfPixel;
    vec4 sum = textureLod(uInTex, uv, 0.0) * 4.0
             + textureLod(uInTex, uv - hp, 0.0)
             + textureLod(uInTex, uv + hp, 0.0)
             + textureLod(uInTex, uv + vec2(hp.x, -hp.y), 0.0)
             + textureLod(uInTex, uv - vec2(hp.x, -hp.y), 0.0);
    imageStore(uOutImg, gid, vec4(clamp(sum.rgb * 0.125, 0.0, 1.0), 1.0));
}
"""

    const val KAWASE_UP_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uOutSize;
uniform vec2 uHalfPixel;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uOutSize.x || gid.y >= uOutSize.y) return;
    vec2 uv = (vec2(gid) + 0.5) / vec2(uOutSize);
    vec2 hp = uHalfPixel;
    vec4 sum = textureLod(uInTex, uv + vec2(-hp.x * 2.0, 0.0), 0.0)
             + textureLod(uInTex, uv + vec2(-hp.x, hp.y), 0.0) * 2.0
             + textureLod(uInTex, uv + vec2(0.0, hp.y * 2.0), 0.0)
             + textureLod(uInTex, uv + vec2(hp.x, hp.y), 0.0) * 2.0
             + textureLod(uInTex, uv + vec2(hp.x * 2.0, 0.0), 0.0)
             + textureLod(uInTex, uv + vec2(hp.x, -hp.y), 0.0) * 2.0
             + textureLod(uInTex, uv + vec2(0.0, -hp.y * 2.0), 0.0)
             + textureLod(uInTex, uv + vec2(-hp.x, -hp.y), 0.0) * 2.0;
    imageStore(uOutImg, gid, vec4(clamp(sum.rgb * (1.0 / 12.0), 0.0, 1.0), 1.0));
}
"""

    // =========================================================================
    // 5. Algorithm (d): Smol Gaussian (2x Box Downsample + 4-Tap Cubic B-Spline)
    // =========================================================================
    const val BOX_DOWN_2X_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uOutSize;
uniform vec2 uInvInSize;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uOutSize.x || gid.y >= uOutSize.y) return;
    vec2 uv = ((vec2(gid) + 0.5) * 2.0) * uInvInSize;
    vec4 c = textureLod(uInTex, uv, 0.0);
    imageStore(uOutImg, gid, vec4(c.rgb, 1.0));
}
"""

    const val CUBIC_BSPLINE_UPSAMPLE_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uOutSize;
uniform vec2 uInSize;

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uOutSize.x || gid.y >= uOutSize.y) return;
    vec2 uv = (vec2(gid) + 0.5) / vec2(uOutSize);
    vec2 invTexSize = 1.0 / uInSize;
    vec2 texPos = (vec2(gid) + 0.5) / round(float(uOutSize.x) / uInSize.x) - 0.5;
    vec2 i = floor(texPos);
    vec2 f = texPos - i;
    vec2 f2 = f * f;
    vec2 f3 = f2 * f;

    vec2 w0 = (1.0 / 6.0) * (-f3 + 3.0 * f2 - 3.0 * f + 1.0);
    vec2 w1 = (1.0 / 6.0) * (3.0 * f3 - 6.0 * f2 + 4.0);
    vec2 w2 = (1.0 / 6.0) * (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0);
    vec2 w3 = (1.0 / 6.0) * f3;

    vec2 g0 = w0 + w1;
    vec2 g1 = w2 + w3;
    vec2 h0 = (w1 / g0) - 0.5 + i;
    vec2 h1 = (w3 / g1) + 1.5 + i;

    vec4 s00 = textureLod(uInTex, h0 * invTexSize, 0.0);
    vec4 s10 = textureLod(uInTex, vec2(h1.x, h0.y) * invTexSize, 0.0);
    vec4 s01 = textureLod(uInTex, vec2(h0.x, h1.y) * invTexSize, 0.0);
    vec4 s11 = textureLod(uInTex, h1 * invTexSize, 0.0);

    vec4 col = mix(mix(s11, s01, g0.x), mix(s10, s00, g0.x), g0.y);
    imageStore(uOutImg, gid, vec4(clamp(col.rgb, 0.0, 1.0), 1.0));
}
"""

    // =========================================================================
    // 6. Algorithm (e): HyperBlur-Exact Direct Tile Reductions (32x & 16x)
    //    Uses workgroup shared-memory parallel tree reduction (no early barrier exit).
    // =========================================================================
    const val HYPERBLUR_DIRECT_DOWN_32X_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 32, local_size_y = 2, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uCoarseSize;
uniform vec2 uInvSrcSize;

shared vec4 sdata[2][32];

void main() {
    uint lane = gl_LocalInvocationID.x;
    uint slot = gl_LocalInvocationID.y;
    ivec2 coarseId = ivec2(int(gl_WorkGroupID.x * 2u + slot), int(gl_WorkGroupID.y));
    bool inBounds = (coarseId.x < uCoarseSize.x && coarseId.y < uCoarseSize.y);

    vec4 s = vec4(0.0);
    if (inBounds) {
        vec2 base = vec2(coarseId) * 32.0 + vec2(float((lane & 3u) * 8u), float((lane >> 2u) * 4u));
        s = textureLod(uInTex, (base + vec2(1.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(3.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(5.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(7.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(1.0, 3.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(3.0, 3.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(5.0, 3.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(7.0, 3.0)) * uInvSrcSize, 0.0);
        s *= 0.125;
    }
    sdata[slot][lane] = s;
    barrier();

    if (lane < 16u) sdata[slot][lane] += sdata[slot][lane + 16u];
    barrier();
    if (lane < 8u) sdata[slot][lane] += sdata[slot][lane + 8u];
    barrier();
    if (lane < 4u) sdata[slot][lane] += sdata[slot][lane + 4u];
    barrier();
    if (lane < 2u) sdata[slot][lane] += sdata[slot][lane + 2u];
    barrier();
    if (lane == 0u && inBounds) {
        vec4 tot = (sdata[slot][0] + sdata[slot][1]) * (1.0 / 32.0);
        imageStore(uOutImg, coarseId, vec4(clamp(tot.rgb, 0.0, 1.0), 1.0));
    }
}
"""

    const val HYPERBLUR_DIRECT_DOWN_16X_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 4, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uCoarseSize;
uniform vec2 uInvSrcSize;

shared vec4 sdata[4][16];

void main() {
    uint lane = gl_LocalInvocationID.x;
    uint slot = gl_LocalInvocationID.y;
    ivec2 coarseId = ivec2(int(gl_WorkGroupID.x * 4u + slot), int(gl_WorkGroupID.y));
    bool inBounds = (coarseId.x < uCoarseSize.x && coarseId.y < uCoarseSize.y);

    vec4 s = vec4(0.0);
    if (inBounds) {
        vec2 base = vec2(coarseId) * 16.0 + vec2(float((lane & 3u) * 4u), float((lane >> 2u) * 4u));
        s = textureLod(uInTex, (base + vec2(1.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(3.0, 1.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(1.0, 3.0)) * uInvSrcSize, 0.0)
          + textureLod(uInTex, (base + vec2(3.0, 3.0)) * uInvSrcSize, 0.0);
        s *= 0.25;
    }
    sdata[slot][lane] = s;
    barrier();

    if (lane < 8u) sdata[slot][lane] += sdata[slot][lane + 8u];
    barrier();
    if (lane < 4u) sdata[slot][lane] += sdata[slot][lane + 4u];
    barrier();
    if (lane < 2u) sdata[slot][lane] += sdata[slot][lane + 2u];
    barrier();
    if (lane == 0u && inBounds) {
        vec4 tot = (sdata[slot][0] + sdata[slot][1]) * 0.0625;
        imageStore(uOutImg, coarseId, vec4(clamp(tot.rgb, 0.0, 1.0), 1.0));
    }
}
"""

    // =========================================================================
    // 7. Algorithms (f) & (g): HyperBlur BN-RC4 (Static) & T-BN-RC4 (Temporal)
    //    4-Tap Blue-Noise Rotated Centrosymmetric + optional Golden-Ratio rotation
    // =========================================================================
    const val HYPERBLUR_BNRC4_DOWN_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) writeonly uniform highp image2D uOutImg;

uniform ivec2 uCoarseSize;
uniform vec2 uInvSrcSize;
uniform float uScale;
uniform int uTemporalOn;
uniform uint uFrameIdx;

float ign(vec2 p) {
    return fract(52.9829189 * fract(0.06711056 * p.x + 0.00583715 * p.y));
}

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    if (gid.x >= uCoarseSize.x || gid.y >= uCoarseSize.y) return;

    vec2 c = (vec2(gid) + 0.5) * uScale;
    float tPhase1 = (uTemporalOn == 1) ? fract(float(uFrameIdx) * 0.61803398875) : 0.0;
    float tPhase2 = (uTemporalOn == 1) ? fract(float(uFrameIdx) * 0.75487766625) : 0.0;

    float bn1 = fract(ign(vec2(gid)) + tPhase1);
    float bn2 = fract(ign(vec2(gid) + vec2(17.0, 31.0)) + tPhase2);
    float a1 = bn1 * 1.5707963;
    float r = uScale * (0.265 + 0.140 * bn2);
    vec2 u = r * vec2(cos(a1), sin(a1));
    vec2 v = vec2(-u.y, u.x);

    vec4 sum = textureLod(uInTex, (c + u) * uInvSrcSize, 0.0)
             + textureLod(uInTex, (c - u) * uInvSrcSize, 0.0)
             + textureLod(uInTex, (c + v) * uInvSrcSize, 0.0)
             + textureLod(uInTex, (c - v) * uInvSrcSize, 0.0);
    imageStore(uOutImg, gid, vec4(clamp(sum.rgb * 0.25, 0.0, 1.0), 1.0));
}
"""

    // =========================================================================
    // 8. Fused Shared-Memory 2D Residual Gaussian + Optional 3x3 Variance-Clamped EMA
    // =========================================================================
    const val COARSE_FUSED_RESIDUAL_TAA_CS = """#version 310 es
precision highp float;
precision highp int;

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(binding = 0) uniform highp sampler2D uInTex;
layout(rgba8, binding = 0) readonly uniform highp image2D uHistImg;
layout(rgba8, binding = 1) writeonly uniform highp image2D uOutImg;

layout(std430, binding = 0) readonly buffer TapBuffer {
    vec2 taps[];
} uTapBuf;

uniform ivec2 uCoarseSize;
uniform vec2 uInvCoarseSize;
uniform int uNumPairs;
uniform int uTemporalOn;
uniform uint uFrameIdx;
uniform float uTaaAlpha;
uniform float uTaaGamma;

shared vec4 smem[40][18];

void main() {
    ivec2 gid = ivec2(gl_GlobalInvocationID.xy);
    ivec2 tid = ivec2(gl_LocalInvocationID.xy);
    ivec2 wg = ivec2(gl_WorkGroupID.xy);

    int vHalo = (uNumPairs > 0) ? min(int(ceil(uTapBuf.taps[uNumPairs].y + 0.5)), 12) : 1;
    vHalo = max(vHalo, 1);
    int baseX = wg.x * 16 - 1;
    int baseY = wg.y * 16 - vHalo;
    int totalRows = 16 + 2 * vHalo;

    int tid1d = tid.y * 16 + tid.x;
    int totalCells = totalRows * 18;
    for (int idx = tid1d; idx < totalCells; idx += 256) {
        int r = idx / 18;
        int c = idx - r * 18;
        vec2 center = vec2(float(baseX + c) + 0.5, float(baseY + r) + 0.5) * uInvCoarseSize;
        vec4 sum = textureLod(uInTex, center, 0.0) * uTapBuf.taps[0].x;
        for (int i = 1; i <= uNumPairs; ++i) {
            vec2 off = vec2(uTapBuf.taps[i].y * uInvCoarseSize.x, 0.0);
            sum += (textureLod(uInTex, center + off, 0.0) +
                    textureLod(uInTex, center - off, 0.0)) * uTapBuf.taps[i].x;
        }
        smem[r][c] = sum;
    }
    barrier();

    int cy = tid.y + vHalo;
    int cx = tid.x + 1;
    vec4 vsum = smem[cy][cx] * uTapBuf.taps[0].x;
    for (int i = 1; i <= uNumPairs; ++i) {
        float off = uTapBuf.taps[i].y;
        float wt = uTapBuf.taps[i].x;
        int i0 = int(floor(off));
        float frac = off - float(i0);
        vsum += (mix(smem[cy + i0][cx], smem[cy + i0 + 1][cx], frac) +
                 mix(smem[cy - i0][cx], smem[cy - i0 - 1][cx], frac)) * wt;
    }

    if (gid.x >= uCoarseSize.x || gid.y >= uCoarseSize.y) return;

    if (uTemporalOn == 0 || uFrameIdx == 0u) {
        imageStore(uOutImg, gid, vec4(clamp(vsum.rgb, 0.0, 1.0), 1.0));
        return;
    }

    // Fused 3x3 variance-clamped temporal accumulation directly from shared memory!
    vec3 m1 = vec3(0.0);
    vec3 m2 = vec3(0.0);
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            vec3 s = smem[cy + dy][cx + dx].rgb;
            m1 += s;
            m2 += s * s;
        }
    }
    m1 /= 9.0;
    vec3 sigmaLoc = sqrt(max(m2 / 9.0 - m1 * m1, vec3(0.0)));
    vec3 boxMin = min(vsum.rgb, m1 - uTaaGamma * sigmaLoc);
    vec3 boxMax = max(vsum.rgb, m1 + uTaaGamma * sigmaLoc);

    vec3 hist = imageLoad(uHistImg, gid).rgb;
    vec3 clampedHist = clamp(hist, boxMin, boxMax);
    vec3 blended = mix(clampedHist, vsum.rgb, uTaaAlpha);
    imageStore(uOutImg, gid, vec4(clamp(blended, 0.0, 1.0), 1.0));
}
"""

    // =========================================================================
    // 9. Live Liquid Glass Demo Shaders (Full-Screen Triangle + 4-Tap Cubic B-Spline)
    // =========================================================================
    const val LIQUID_GLASS_VS = """#version 310 es
precision highp float;

out vec2 vScreenUv;

void main() {
    // Full-screen triangle covering NDC [-1, 1]
    vec2 pos = vec2(
        (gl_VertexID == 1) ? 3.0 : -1.0,
        (gl_VertexID == 2) ? 3.0 : -1.0
    );
    gl_Position = vec4(pos, 0.0, 1.0);
    // Flip Y so UV (0, 0) = top-left of bitmap, (1, 1) = bottom-right
    vScreenUv = vec2(pos.x * 0.5 + 0.5, 0.5 - pos.y * 0.5);
}
"""

    const val LIQUID_GLASS_FS = """#version 310 es
precision highp float;

in vec2 vScreenUv;
out vec4 fragColor;

layout(binding = 0) uniform highp sampler2D uBgTex;
layout(binding = 1) uniform highp sampler2D uCoarseTex;

uniform vec2 uViewportSize;
uniform vec2 uBgSize;
uniform vec2 uCoarseSize;
uniform float uTime;

float ign(vec2 p) {
    return fract(52.9829189 * fract(0.06711056 * p.x + 0.00583715 * p.y));
}

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

float mapGlass(vec2 p, vec2 cardCenter, vec2 cardHalf, float cardR, vec2 orbCenter, vec2 orbHalf, float orbR) {
    float dCard = sdRoundedBox(p - cardCenter, cardHalf, cardR);
    float dOrb = sdRoundedBox(p - orbCenter, orbHalf, orbR);
    return smin(dOrb, dCard, 0.045);
}

vec4 sampleCubicBSpline4Tap(vec2 uv) {
    vec2 invTexSize = 1.0 / uCoarseSize;
    vec2 texPos = uv * (vec2(textureSize(uBgTex, 0)) / 16.0) - 0.5;
    vec2 i = floor(texPos);
    vec2 f = texPos - i;
    vec2 f2 = f * f;
    vec2 f3 = f2 * f;

    vec2 w0 = (1.0 / 6.0) * (-f3 + 3.0 * f2 - 3.0 * f + 1.0);
    vec2 w1 = (1.0 / 6.0) * (3.0 * f3 - 6.0 * f2 + 4.0);
    vec2 w2 = (1.0 / 6.0) * (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0);
    vec2 w3 = (1.0 / 6.0) * f3;

    vec2 g0 = w0 + w1;
    vec2 g1 = w2 + w3;
    vec2 h0 = (w1 / g0) - 0.5 + i;
    vec2 h1 = (w3 / g1) + 1.5 + i;

    vec4 s00 = texture(uCoarseTex, clamp(h0 * invTexSize, vec2(0.001), vec2(0.999)));
    vec4 s10 = texture(uCoarseTex, clamp(vec2(h1.x, h0.y) * invTexSize, vec2(0.001), vec2(0.999)));
    vec4 s01 = texture(uCoarseTex, clamp(vec2(h0.x, h1.y) * invTexSize, vec2(0.001), vec2(0.999)));
    vec4 s11 = texture(uCoarseTex, clamp(h1 * invTexSize, vec2(0.001), vec2(0.999)));

    return mix(mix(s11, s01, g0.x), mix(s10, s00, g0.x), g0.y);
}

vec2 coverUv(vec2 screenUv) {
    float viewAspect = uViewportSize.x / max(uViewportSize.y, 1.0);
    float bgAspect = uBgSize.x / max(uBgSize.y, 1.0);
    vec2 scale = vec2(1.0);
    if (viewAspect > bgAspect) {
        scale.y = bgAspect / viewAspect;
    } else {
        scale.x = viewAspect / bgAspect;
    }
    return (screenUv - 0.5) * scale + 0.5;
}

void main() {
    vec2 imgUv = coverUv(vScreenUv);
    vec3 sharp = texture(uBgTex, clamp(imgUv, vec2(0.001), vec2(0.999))).rgb;

    // Aspect-normalized coordinates centered at screen center (height = 1.0)
    float aspect = uViewportSize.x / max(uViewportSize.y, 1.0);
    vec2 p = vec2((vScreenUv.x - 0.5) * aspect, vScreenUv.y - 0.5);

    // Primary Liquid Glass frosted card gliding smoothly across Tokyo Neon
    vec2 cardCenter = vec2(
        0.22 * aspect * sin(uTime * 0.65) + 0.14 * aspect,
        0.16 * cos(uTime * 0.90) + 0.04
    );
    vec2 cardHalf = vec2(0.26 * aspect, 0.25);
    float cardRadius = 0.065;

    // Secondary floating Liquid Glass lens pill gliding in counterpoint
    vec2 orbCenter = vec2(
        -0.25 * aspect * cos(uTime * 0.55) - 0.10 * aspect,
        0.22 * sin(uTime * 0.80) + 0.18
    );
    vec2 orbHalf = vec2(0.14 * aspect, 0.085);
    float orbRadius = 0.085;

    float d = mapGlass(p, cardCenter, cardHalf, cardRadius, orbCenter, orbHalf, orbRadius);

    // Smooth C1 SDF gradient for Liquid Glass curved bezel refraction
    vec2 eps = vec2(0.0025, 0.0);
    float dPx = mapGlass(p + eps.xy, cardCenter, cardHalf, cardRadius, orbCenter, orbHalf, orbRadius);
    float dPy = mapGlass(p + eps.yx, cardCenter, cardHalf, cardRadius, orbCenter, orbHalf, orbRadius);
    vec2 grad = normalize(vec2(dPx - d, dPy - d) + vec2(1e-5));

    // Soft drop shadow outside the glass card
    float shadow = exp(-max(d, 0.0) * 18.0) * 0.42;
    vec3 color = sharp * (1.0 - shadow * smoothstep(-0.005, 0.015, d));

    // Inside the Liquid Glass card: rim lens refraction + chromatic dispersion + 4-tap Cubic B-Spline
    float mask = 1.0 - smoothstep(-0.0025, 0.0025, d);
    if (mask > 0.001) {
        float rimZone = smoothstep(-0.075, 0.0, d); // strongest curvature near glass edge
        float refractStrength = 0.032 * rimZone * rimZone;
        vec2 refractDir = vec2(grad.x / max(aspect, 0.5), grad.y);

        vec2 uvR = imgUv - refractDir * (refractStrength * 1.18);
        vec2 uvG = imgUv - refractDir * refractStrength;
        vec2 uvB = imgUv - refractDir * (refractStrength * 0.82);

        vec3 glassBlur;
        glassBlur.r = sampleCubicBSpline4Tap(uvR).r;
        glassBlur.g = sampleCubicBSpline4Tap(uvG).g;
        glassBlur.b = sampleCubicBSpline4Tap(uvB).b;

        // Subtle saturation boost & cool translucent Apple Liquid Glass tint
        float lum = dot(glassBlur, vec3(0.2126, 0.7152, 0.0722));
        glassBlur = mix(vec3(lum), glassBlur, 1.22);
        vec3 tinted = mix(glassBlur, vec3(0.86, 0.94, 1.0), 0.14);

        // Top-left specular reflection & crisp glass Fresnel bezel highlight
        float specBezel = pow(clamp(1.0 - abs(d) / 0.012, 0.0, 1.0), 2.2);
        float lightAlign = clamp(dot(-grad, normalize(vec2(-0.6, -0.8))) * 0.5 + 0.5, 0.0, 1.0);
        vec3 rimGlow = mix(vec3(0.35, 0.82, 1.0), vec3(1.0, 0.98, 1.0), lightAlign) * specBezel * (0.45 + 0.45 * lightAlign);

        // Subtle diagonal sheen across glass face
        float sheen = smoothstep(0.18, -0.22, (p.x - cardCenter.x) * 0.5 + (p.y - cardCenter.y)) * 0.08;

        vec3 glassCol = tinted + rimGlow + vec3(sheen);
        color = mix(color, glassCol, mask);
    }

    // Interleaved Gradient Noise 1-LSB dithering to prevent 8-bit banding
    float dither = (ign(gl_FragCoord.xy) - 0.5) / 255.0;
    fragColor = vec4(clamp(color + dither, 0.0, 1.0), 1.0);
}
"""

    fun compileComputeProgram(name: String, source: String): Int {
        val shader = GLES31.glCreateShader(GLES31.GL_COMPUTE_SHADER)
        if (shader == 0) {
            Log.e(TAG, "Failed to create compute shader object for $name")
            return 0
        }
        GLES31.glShaderSource(shader, source)
        GLES31.glCompileShader(shader)

        val compileStatus = IntArray(1)
        GLES31.glGetShaderiv(shader, GLES31.GL_COMPILE_STATUS, compileStatus, 0)
        val shaderLog = GLES31.glGetShaderInfoLog(shader).trim()
        if (compileStatus[0] == 0) {
            Log.e(TAG, "Compute shader compile FAILED [$name]: $shaderLog")
            GLES31.glDeleteShader(shader)
            return 0
        } else if (shaderLog.isNotEmpty()) {
            Log.w(TAG, "Compute shader info [$name]: $shaderLog")
        }

        val program = GLES31.glCreateProgram()
        GLES31.glAttachShader(program, shader)
        GLES31.glLinkProgram(program)

        val linkStatus = IntArray(1)
        GLES31.glGetProgramiv(program, GLES31.GL_LINK_STATUS, linkStatus, 0)
        val progLog = GLES31.glGetProgramInfoLog(program).trim()
        GLES31.glDeleteShader(shader)
        if (linkStatus[0] == 0) {
            Log.e(TAG, "Compute program link FAILED [$name]: $progLog")
            GLES31.glDeleteProgram(program)
            return 0
        } else if (progLog.isNotEmpty()) {
            Log.w(TAG, "Compute program info [$name]: $progLog")
        }
        return program
    }

    fun compileGraphicsProgram(name: String, vsSource: String, fsSource: String): Int {
        val vs = compileStage(name + "_VS", GLES31.GL_VERTEX_SHADER, vsSource)
        if (vs == 0) return 0
        val fs = compileStage(name + "_FS", GLES31.GL_FRAGMENT_SHADER, fsSource)
        if (fs == 0) {
            GLES31.glDeleteShader(vs)
            return 0
        }

        val program = GLES31.glCreateProgram()
        GLES31.glAttachShader(program, vs)
        GLES31.glAttachShader(program, fs)
        GLES31.glLinkProgram(program)

        val linkStatus = IntArray(1)
        GLES31.glGetProgramiv(program, GLES31.GL_LINK_STATUS, linkStatus, 0)
        val progLog = GLES31.glGetProgramInfoLog(program).trim()
        GLES31.glDeleteShader(vs)
        GLES31.glDeleteShader(fs)
        if (linkStatus[0] == 0) {
            Log.e(TAG, "Graphics program link FAILED [$name]: $progLog")
            GLES31.glDeleteProgram(program)
            return 0
        } else if (progLog.isNotEmpty()) {
            Log.w(TAG, "Graphics program info [$name]: $progLog")
        }
        return program
    }

    private fun compileStage(name: String, type: Int, source: String): Int {
        val shader = GLES31.glCreateShader(type)
        if (shader == 0) return 0
        GLES31.glShaderSource(shader, source)
        GLES31.glCompileShader(shader)
        val status = IntArray(1)
        GLES31.glGetShaderiv(shader, GLES31.GL_COMPILE_STATUS, status, 0)
        val log = GLES31.glGetShaderInfoLog(shader).trim()
        if (status[0] == 0) {
            Log.e(TAG, "Shader compile FAILED [$name]: $log")
            GLES31.glDeleteShader(shader)
            return 0
        } else if (log.isNotEmpty()) {
            Log.w(TAG, "Shader info [$name]: $log")
        }
        return shader
    }
}
