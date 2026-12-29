#version 460 core
#include <flutter/runtime_effect.glsl>

// Pure Flutter Impeller + Skia compatible GLSL Shader:
// Sigg & Hadwiger 4-Tap Hardware Cubic B-Spline Zero-Copy Glass Reconstruction
uniform vec2 uSize;
uniform vec2 uTexSize;
uniform float uSigma;
uniform float uSplitX;
uniform float uDiffMode;
uniform float uGlassTint;
uniform sampler2D uCoarseTex;

out vec4 fragColor;

float ign(vec2 p) {
    return fract(52.9829189 * fract(0.06711056 * p.x + 0.00583715 * p.y));
}

void main() {
    vec2 fragCoord = FlutterFragCoord().xy;
    vec2 uv = fragCoord / uSize;

    // Inline Sigg & Hadwiger 4-Tap Hardware Bilinear Cubic B-Spline Reconstruction
    vec2 invTexSize = vec2(1.0) / uTexSize;
    vec2 texPos = uv * uTexSize - vec2(0.5);
    vec2 i = floor(texPos);
    vec2 f = texPos - i;
    vec2 f2 = f * f;
    vec2 f3 = f2 * f;

    vec2 w0 = (1.0 / 6.0) * (-f3 + 3.0 * f2 - 3.0 * f + vec2(1.0));
    vec2 w1 = (1.0 / 6.0) * (3.0 * f3 - 6.0 * f2 + vec2(4.0));
    vec2 w2 = (1.0 / 6.0) * (-3.0 * f3 + 3.0 * f2 + 3.0 * f + vec2(1.0));
    vec2 w3 = (1.0 / 6.0) * f3;

    vec2 g0 = w0 + w1;
    vec2 g1 = w2 + w3;
    vec2 h0 = (w1 / g0) - vec2(0.5) + i;
    vec2 h1 = (w3 / g1) + vec2(1.5) + i;

    vec4 s00 = texture(uCoarseTex, clamp(h0 * invTexSize, 0.001, 0.999));
    vec4 s10 = texture(uCoarseTex, clamp(vec2(h1.x, h0.y) * invTexSize, 0.001, 0.999));
    vec4 s01 = texture(uCoarseTex, clamp(vec2(h0.x, h1.y) * invTexSize, 0.001, 0.999));
    vec4 s11 = texture(uCoarseTex, clamp(h1 * invTexSize, 0.001, 0.999));

    vec4 col = mix(mix(s11, s01, g0.x), mix(s10, s00, g0.x), g0.y);

    float dither = (ign(fragCoord) - 0.5) / 255.0;
    vec3 glass = mix(col.rgb, vec3(0.92, 0.96, 1.0), uGlassTint * 0.12);
    float spec = pow(clamp(1.0 - uv.y, 0.0, 1.0), 4.0) * uGlassTint * 0.15;
    fragColor = vec4(clamp(glass + spec + dither, 0.0, 1.0), 1.0);
}
