/* ==========================================================================
   HyperBlur — WebGL2 GPU-Accelerated Keynote Scrollytelling & Live Playground
   Real GPU HyperBlur (BN-RC4 / T-BN-RC4 / Coverage + 4-Tap Cubic B-Spline)
   Zero CPU pixel loops · Zero shadowBlur · Zero DOM thrash · Animation via requestAnimationFrame
   ========================================================================== */

(() => {
  'use strict';

  // --------------------------------------------------------------------------
  // Math & Easing Helpers
  // --------------------------------------------------------------------------
  const TAU = Math.PI * 2;
  const PHI = 1.618033988749895;
  const GOLDEN_ANGLE = PHI * (Math.PI * 0.5);

  const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
  const lerp = (a, b, t) => a + (b - a) * t;
  const smoothstep = (e0, e1, x) => {
    const t = clamp((x - e0) / (e1 - e0), 0, 1);
    return t * t * (3 - 2 * t);
  };
  const easeOutCubic = (t) => 1 - Math.pow(1 - clamp(t, 0, 1), 3);
  const easeInOutCubic = (t) => {
    const x = clamp(t, 0, 1);
    return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
  };

  function ign(x, y) {
    return (52.9829189 * ((0.06711056 * x + 0.00583715 * y) % 1)) % 1;
  }

  function roundRectPath(ctx, x, y, w, h, r) {
    const rad = Math.min(r, w * 0.5, h * 0.5);
    ctx.beginPath();
    ctx.moveTo(x + rad, y);
    ctx.arcTo(x + w, y, x + w, y + h, rad);
    ctx.arcTo(x + w, y + h, x, y + h, rad);
    ctx.arcTo(x, y + h, x, y, rad);
    ctx.arcTo(x, y, x + w, y, rad);
    ctx.closePath();
  }

  function coverRect(imgW, imgH, boxW, boxH) {
    const imgRatio = imgW / imgH;
    const boxRatio = boxW / boxH;
    let dw, dh, dx, dy;
    if (boxRatio > imgRatio) {
      dw = boxW;
      dh = boxW / imgRatio;
      dx = 0;
      dy = (boxH - dh) * 0.5;
    } else {
      dh = boxH;
      dw = boxH * imgRatio;
      dx = (boxW - dw) * 0.5;
      dy = 0;
    }
    return { dx, dy, dw, dh };
  }

  // Fast soft halo replacement for expensive 2D ctx.shadowBlur
  function drawGlowDot(ctx, x, y, r, coreColor, glowRgba) {
    ctx.fillStyle = glowRgba;
    ctx.beginPath();
    ctx.arc(x, y, r * 2.4, 0, TAU);
    ctx.fill();
    ctx.fillStyle = coreColor;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, TAU);
    ctx.fill();
  }

  // --------------------------------------------------------------------------
  // Shared WebGL2 Shader Utilities
  // --------------------------------------------------------------------------
  const VS_FULLSCREEN = `#version 300 es
    precision highp float;
    out vec2 vUv;
    void main() {
      vec2 pos = vec2((gl_VertexID == 1) ? 3.0 : -1.0, (gl_VertexID == 2) ? 3.0 : -1.0);
      vUv = pos * 0.5 + 0.5;
      gl_Position = vec4(pos, 0.0, 1.0);
    }
  `;

  // Shared GLSL snippet: Sigg & Hadwiger 4-Tap Hardware Cubic B-Spline
  const GLSL_CUBIC_BSPLINE = `
    vec4 sampleCubicBSpline(sampler2D tex, vec2 uv, vec2 texSize) {
      vec2 invSize = 1.0 / texSize;
      vec2 texPos = uv * texSize - 0.5;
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
      vec2 h0 = (w1 / max(g0, vec2(1e-5))) - 0.5 + i;
      vec2 h1 = (w3 / max(g1, vec2(1e-5))) + 1.5 + i;

      vec2 tc0 = clamp(h0 * invSize, 0.5 * invSize, 1.0 - 0.5 * invSize);
      vec2 tc1 = clamp(h1 * invSize, 0.5 * invSize, 1.0 - 0.5 * invSize);

      vec4 s00 = texture(tex, vec2(tc0.x, tc0.y));
      vec4 s10 = texture(tex, vec2(tc1.x, tc0.y));
      vec4 s01 = texture(tex, vec2(tc0.x, tc1.y));
      vec4 s11 = texture(tex, vec2(tc1.x, tc1.y));
      return mix(mix(s11, s01, g0.x), mix(s10, s00, g0.x), g0.y);
    }
  `;

  // Pass 1: Direct Coarse Lattice Downsample (BN-RC4 / T-BN-RC4 / Coverage)
  const FS_DOWNSAMPLE = `#version 300 es
    precision highp float;
    in vec2 vUv;
    out vec4 fragColor;

    uniform sampler2D uSrc;
    uniform vec2 uCoarseSize;
    uniform vec4 uUvBounds; // (u0, v0, u1, v1)
    uniform int uMode;      // 0 = Static BN-RC4, 1 = Temporal T-BN-RC4, 2 = 16 complementary positions
    uniform float uPhase;

    float ign(vec2 p) {
      return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
    }

    void main() {
      vec2 gid = floor(vUv * uCoarseSize);
      vec2 span = uUvBounds.zw - uUvBounds.xy;
      vec2 cellUv = span / uCoarseSize;
      vec2 center = uUvBounds.xy + (gid + 0.5) * cellUv;

      if (uMode == 2) {
        vec4 acc = vec4(0.0);
        // Normalized positions only. This preview can have a nonintegral
        // source stride and does not use the matched residual kernel.
        int phase = (int(gid.x) & 3) * 4 + (int(gid.y) & 3);
        for (int i = 0; i < 16; ++i) {
          int reverse = ((i & 1) << 3) | ((i & 2) << 1) | ((i & 4) >> 1) | (i >> 3);
          int parity = (i ^ (i >> 1) ^ (i >> 2) ^ (i >> 3)) & 1;
          int j = reverse ^ (15 * parity) ^ phase;
          vec2 off = (vec2(float(j), float(i)) - 7.5) * (cellUv / 16.0);
          acc += texture(uSrc, center + off);
        }
        fragColor = acc * (1.0 / 16.0);
      } else {
        float xi1 = fract(ign(gid) + (uMode == 1 ? uPhase : 0.0));
        float xi2 = fract(ign(gid + vec2(17.0, 31.0)) + (uMode == 1 ? uPhase * 0.754877 : 0.0));
        float theta = xi1 * 1.57079632679;
        float r = 0.265 + 0.145 * xi2;
        vec2 u = vec2(cos(theta), sin(theta)) * r * cellUv;
        vec2 v = vec2(-sin(theta), cos(theta)) * r * cellUv;
        vec4 acc = texture(uSrc, clamp(center + u, 0.001, 0.999))
                 + texture(uSrc, clamp(center - u, 0.001, 0.999))
                 + texture(uSrc, clamp(center + v, 0.001, 0.999))
                 + texture(uSrc, clamp(center - v, 0.001, 0.999));
        fragColor = acc * 0.25;
      }
    }
  `;

  // Pass 2: 5x5 Residual Gaussian + Optional 3x3 Variance-Clamped Temporal EMA
  const FS_RESIDUAL_EMA = `#version 300 es
    precision highp float;
    in vec2 vUv;
    out vec4 fragColor;

    uniform sampler2D uCoarse;
    uniform sampler2D uHist;
    uniform vec2 uCoarseSize;
    uniform vec2 uShiftCells;
    uniform float uSigmaRes;
    uniform int uUseTemporal;
    uniform int uHasHist;

    void main() {
      vec2 invSize = 1.0 / uCoarseSize;
      float inv2s2 = 0.5 / max(uSigmaRes * uSigmaRes, 0.12);
      vec3 acc = vec3(0.0);
      float wSum = 0.0;

      for (int dy = -2; dy <= 2; ++dy) {
        float wy = exp(-float(dy * dy) * inv2s2);
        for (int dx = -2; dx <= 2; ++dx) {
          float w = wy * exp(-float(dx * dx) * inv2s2);
          vec2 tc = clamp(vUv + vec2(float(dx), float(dy)) * invSize, 0.5 * invSize, 1.0 - 0.5 * invSize);
          acc += texture(uCoarse, tc).rgb * w;
          wSum += w;
        }
      }
      vec3 cur = acc / wSum;

      if (uUseTemporal == 1 && uHasHist == 1) {
        // 3x3 neighborhood variance clamping on coarse grid
        vec3 m1 = vec3(0.0);
        vec3 m2 = vec3(0.0);
        for (int dy = -1; dy <= 1; ++dy) {
          for (int dx = -1; dx <= 1; ++dx) {
            vec2 tc = clamp(vUv + vec2(float(dx), float(dy)) * invSize, 0.5 * invSize, 1.0 - 0.5 * invSize);
            vec3 s = texture(uCoarse, tc).rgb;
            m1 += s;
            m2 += s * s;
          }
        }
        m1 *= (1.0 / 9.0);
        vec3 sig = sqrt(max(vec3(0.0), m2 * (1.0 / 9.0) - m1 * m1));
        vec2 prevUv = clamp(vUv + uShiftCells * invSize, 0.5 * invSize, 1.0 - 0.5 * invSize);
        vec3 hist = texture(uHist, prevUv).rgb;
        vec3 cHist = clamp(hist, m1 - 1.35 * sig, m1 + 1.35 * sig);
        cur = mix(cHist, cur, 0.22);
      }

      fragColor = vec4(cur, 1.0);
    }
  `;

  // Hero Display Shader: Full-Bleed Sharp Scene + Real Shared Refractive Chromatic Liquid Glass Lens
  const FS_HERO_GLASS = `#version 300 es
    precision highp float;
    in vec2 vUv;
    out vec4 fragColor;

    uniform sampler2D uSharp;
    uniform sampler2D uCoarse;
    uniform vec2 uViewport;
    uniform vec2 uCoarseSize;
    uniform vec4 uCover;    // (scaleX, scaleY, offsetX, offsetY) mapping viewport UV -> image UV
    uniform vec4 uLensRect; // (cx, cy, halfW, halfH) in pixels
    uniform float uRadius;  // corner radius in pixels

    ${GLSL_CUBIC_BSPLINE}

    float sdRoundedBox(vec2 p, vec2 b, float r) {
      vec2 q = abs(p) - b + r;
      return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    }

    vec3 applyVibrancy(vec3 rgb, float sat) {
      float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
      return clamp(mix(vec3(luma), rgb, sat), 0.0, 1.0);
    }

    void main() {
      vec2 uvTop = vec2(vUv.x, 1.0 - vUv.y);
      vec2 px = uvTop * uViewport;
      vec2 imgUvTop = uvTop * uCover.xy + uCover.zw;
      vec2 imgUv = vec2(imgUvTop.x, 1.0 - imgUvTop.y);
      vec3 baseCol = texture(uSharp, clamp(imgUv, 0.001, 0.999)).rgb;

      vec2 p = px - uLensRect.xy;
      float sd = sdRoundedBox(p, uLensRect.zw, uRadius);

      // Analytical ambient drop shadow outside glass
      if (sd > 0.0) {
        vec2 shP = px - (uLensRect.xy + vec2(0.0, 14.0));
        float shSd = sdRoundedBox(shP, uLensRect.zw, uRadius);
        float shadow = exp(-max(shSd, 0.0) * 0.045) * 0.48;
        fragColor = vec4(baseCol * (1.0 - shadow), 1.0);
        return;
      }

      // Inside Liquid Glass: optical bevel refraction + RGB chromatic dispersion!
      float edgeDist = clamp(-sd / 34.0, 0.0, 1.0);
      float bevel = pow(1.0 - edgeDist, 2.2);
      vec2 dir = normalize(p + vec2(1e-4));
      vec2 refractPx = -dir * bevel * 16.0;

      // Subtle 1.045x optical lens magnification around lens center
      vec2 lensPx = uLensRect.xy + (px - uLensRect.xy) / 1.045;
      vec2 uvRTop = ((lensPx + refractPx * 1.24) / uViewport) * uCover.xy + uCover.zw;
      vec2 uvGTop = ((lensPx + refractPx * 1.00) / uViewport) * uCover.xy + uCover.zw;
      vec2 uvBTop = ((lensPx + refractPx * 0.78) / uViewport) * uCover.xy + uCover.zw;
      vec2 uvR = vec2(uvRTop.x, 1.0 - uvRTop.y);
      vec2 uvG = vec2(uvGTop.x, 1.0 - uvGTop.y);
      vec2 uvB = vec2(uvBTop.x, 1.0 - uvBTop.y);

      float r = sampleCubicBSpline(uCoarse, clamp(uvR, 0.002, 0.998), uCoarseSize).r;
      float g = sampleCubicBSpline(uCoarse, clamp(uvG, 0.002, 0.998), uCoarseSize).g;
      float b = sampleCubicBSpline(uCoarse, clamp(uvB, 0.002, 0.998), uCoarseSize).b;
      vec3 glass = applyVibrancy(vec3(r, g, b), 1.28);

      // Subtle glass depth gradient + top caustic specular sheen
      vec2 localUv = (p + uLensRect.zw) / (2.0 * uLensRect.zw);
      float topGrad = clamp(1.0 - localUv.y, 0.0, 1.0);
      glass = mix(glass, vec3(0.95, 0.98, 1.0), 0.06 + 0.11 * topGrad);

      float sheenDist = length((localUv - vec2(0.32, 0.05)) * vec2(1.0, 1.8));
      glass += vec3(1.0) * exp(-sheenDist * sheenDist * 3.2) * 0.18;

      // Chromatic dispersion prism rim + crisp Fresnel bevel
      float rim = smoothstep(-5.5, -0.5, sd);
      float outerLine = smoothstep(-2.2, -0.2, sd);
      vec3 prism = mix(vec3(0.0, 0.90, 1.0), vec3(1.0, 0.27, 0.42), clamp(localUv.x * 0.65 + localUv.y * 0.55, 0.0, 1.0));
      float topLight = clamp(0.42 + 0.58 * (-dir.y * 0.75 - dir.x * 0.35), 0.22, 1.0);
      glass += prism * outerLine * 0.42;
      glass += vec3(0.92, 0.97, 1.0) * rim * 0.48 * topLight;
      glass += vec3(0.22, 0.78, 1.0) * bevel * 0.10;

      // Anti-aliased SDF edge blend
      float aa = smoothstep(0.0, -1.5, sd);
      fragColor = vec4(mix(baseCol, clamp(glass, 0.0, 1.0), aa), 1.0);
    }
  `;

  // Playground Display Shader: Left Sharp Original vs Right Live GPU Cubic B-Spline HyperBlur
  const FS_PLAYGROUND_DISPLAY = `#version 300 es
    precision highp float;
    in vec2 vUv;
    out vec4 fragColor;

    uniform sampler2D uSharp;
    uniform sampler2D uCoarse;
    uniform vec2 uCoarseSize;
    uniform vec4 uUvBounds; // (u0, v0, u1, v1)
    uniform float uSplit;

    ${GLSL_CUBIC_BSPLINE}

    void main() {
      if (vUv.x < uSplit) {
        vec2 imgUv = mix(uUvBounds.xy, uUvBounds.zw, vUv);
        fragColor = vec4(texture(uSharp, clamp(imgUv, 0.001, 0.999)).rgb, 1.0);
      } else {
        vec3 col = sampleCubicBSpline(uCoarse, clamp(vUv, 0.001, 0.999), uCoarseSize).rgb;
        // Subtle frosted glass sheen on right half
        float t = clamp((vUv.x - uSplit) / max(0.001, 1.0 - uSplit), 0.0, 1.0);
        col = mix(col, vec3(1.0), 0.045 * (1.0 - t));
        col *= (1.0 - 0.08 * t * vUv.y);
        fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
      }
    }
  `;

  function compileShader(gl, type, src) {
    const sh = gl.createShader(type);
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      console.error('WebGL2 shader error:', gl.getShaderInfoLog(sh));
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  function createProgram(gl, vsSrc, fsSrc) {
    const vs = compileShader(gl, gl.VERTEX_SHADER, vsSrc);
    const fs = compileShader(gl, gl.FRAGMENT_SHADER, fsSrc);
    if (!vs || !fs) return null;
    const prog = gl.createProgram();
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.linkProgram(prog);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
      console.error('WebGL2 link error:', gl.getProgramInfoLog(prog));
      gl.deleteProgram(prog);
      return null;
    }
    return prog;
  }

  function createTextureFromImage(gl, img) {
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
    return tex;
  }

  function createFBO(gl, w, h) {
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);

    const fb = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    return { fb, tex, w, h };
  }

  // --------------------------------------------------------------------------
  // Asset Loader (Fast Parallel Decode + Pre-baked Scrollytelling Helpers)
  // --------------------------------------------------------------------------
  const Assets = {
    tokyo: null,
    alpine: null,
    ready: false,
    tokyoFrost: null,
    tokyoCoarse: null,
    fallbackPatch: null,
  };

  const FOCUS_U = 0.652;
  const FOCUS_V = 0.256;

  function buildDownsampledFrost(img, wSmall, hSmall, passes) {
    const c1 = document.createElement('canvas');
    c1.width = wSmall;
    c1.height = hSmall;
    const g1 = c1.getContext('2d');
    g1.imageSmoothingEnabled = true;
    g1.imageSmoothingQuality = 'high';
    g1.drawImage(img, 0, 0, wSmall, hSmall);

    const c2 = document.createElement('canvas');
    c2.width = wSmall * 3;
    c2.height = hSmall * 3;
    const g2 = c2.getContext('2d');
    g2.imageSmoothingEnabled = true;
    g2.imageSmoothingQuality = 'high';
    g2.drawImage(c1, 0, 0, c2.width, c2.height);

    if (passes > 1) {
      g1.clearRect(0, 0, wSmall, hSmall);
      g1.drawImage(c2, 0, 0, wSmall, hSmall);
      g2.clearRect(0, 0, c2.width, c2.height);
      g2.drawImage(c1, 0, 0, c2.width, c2.height);
    }
    return c2;
  }

  function buildFallbackNeonPatch(cols, rows) {
    const out = new Uint8Array(cols * rows * 3);
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        const idx = (y * cols + x) * 3;
        const u = x / cols;
        const v = y / rows;
        let r = 16, g = 24, b = 46;
        if (u > 0.12 && u < 0.44 && v > 0.15 && v < 0.82) {
          const stripe = Math.sin(y * 1.15 + x * 0.25) > -0.25;
          r = stripe ? 32 : 185;
          g = stripe ? 212 : 244;
          b = 255;
        } else if (u >= 0.48 && u < 0.78 && v > 0.12 && v < 0.76) {
          const glow = 0.72 + 0.28 * Math.sin(x * 0.9 + y * 0.7);
          r = Math.round(255 * glow);
          g = Math.round(168 * glow);
          b = Math.round(42 * glow);
        } else if (u >= 0.78 && v > 0.22 && v < 0.88) {
          r = 248; g = 68; b = 132;
        } else if (v > 0.76) {
          r = Math.round(40 + 140 * Math.abs(Math.sin(x * 0.6)));
          g = Math.round(110 + 90 * Math.abs(Math.cos(x * 0.4)));
          b = Math.round(190 + 55 * Math.sin(y * 0.8));
        }
        const jitter = (ign(x, y) - 0.5) * 28;
        out[idx] = clamp(Math.round(r + jitter), 8, 255);
        out[idx + 1] = clamp(Math.round(g + jitter), 8, 255);
        out[idx + 2] = clamp(Math.round(b + jitter), 14, 255);
      }
    }
    return { data: out, w: cols, h: rows };
  }

  function loadImage(src) {
    return new Promise((resolve) => {
      const img = new Image();
      img.decoding = 'async';
      img.onload = () => resolve(img);
      img.onerror = () => resolve(null);
      img.src = src;
    });
  }

  async function initAssets() {
    const [tokyo, alpine] = await Promise.all([
      loadImage('assets/tokyo_neon.jpg'),
      loadImage('assets/alpine_golden.jpg'),
    ]);
    Assets.tokyo = tokyo;
    Assets.alpine = alpine;
    Assets.fallbackPatch = buildFallbackNeonPatch(40, 26);

    if (tokyo) {
      Assets.tokyoFrost = buildDownsampledFrost(tokyo, 44, 25, 2);
      Assets.tokyoCoarse = buildDownsampledFrost(tokyo, 56, 32, 1);
      try {
        const patchW = 40, patchH = 26;
        const c = document.createElement('canvas');
        c.width = patchW;
        c.height = patchH;
        const g = c.getContext('2d');
        const sx = Math.round(tokyo.naturalWidth * FOCUS_U - patchW * 0.5);
        const sy = Math.round(tokyo.naturalHeight * FOCUS_V - patchH * 0.5);
        g.drawImage(tokyo, sx, sy, patchW, patchH, 0, 0, patchW, patchH);
        const raw = g.getImageData(0, 0, patchW, patchH).data;
        const rgb = new Uint8Array(patchW * patchH * 3);
        for (let i = 0, j = 0; i < raw.length; i += 4, j += 3) {
          rgb[j] = raw[i];
          rgb[j + 1] = raw[i + 1];
          rgb[j + 2] = raw[i + 2];
        }
        Assets.fallbackPatch = { data: rgb, w: patchW, h: patchH };
      } catch (_e) {
        // file:// fallback already built
      }
    }

    Assets.ready = true;
  }

  // Fast Zero-ShadowBlur Liquid Glass helper (used only in StoryStage Chapter 6 & 2D fallback)
  function drawLiquidGlassPanel2D(ctx, x, y, w, h, radius, frostCanvas, imgRect, labelLeft, labelRight, opacity = 1) {
    if (opacity <= 0.005) return;
    ctx.save();
    ctx.globalAlpha = opacity;

    // Cheap 2-layer ambient shadow (zero shadowBlur)
    roundRectPath(ctx, x - 6, y + 10, w + 12, h + 8, radius + 5);
    ctx.fillStyle = 'rgba(0, 0, 0, 0.30)';
    ctx.fill();

    ctx.save();
    roundRectPath(ctx, x, y, w, h, radius);
    ctx.clip();

    if (frostCanvas) {
      const cx = x + w * 0.5;
      const cy = y + h * 0.5;
      ctx.save();
      ctx.translate(cx, cy);
      ctx.scale(1.045, 1.045);
      ctx.translate(-cx, -cy);
      ctx.imageSmoothingEnabled = true;
      ctx.drawImage(frostCanvas, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
      ctx.restore();
    } else {
      ctx.fillStyle = 'rgba(18, 28, 48, 0.72)';
      ctx.fillRect(x, y, w, h);
    }

    const glassGrad = ctx.createLinearGradient(x, y, x + w * 0.85, y + h);
    glassGrad.addColorStop(0, 'rgba(255, 255, 255, 0.20)');
    glassGrad.addColorStop(0.28, 'rgba(255, 255, 255, 0.05)');
    glassGrad.addColorStop(0.75, 'rgba(12, 20, 36, 0.14)');
    glassGrad.addColorStop(1, 'rgba(56, 189, 248, 0.12)');
    ctx.fillStyle = glassGrad;
    ctx.fillRect(x, y, w, h);

    if (labelLeft || labelRight) {
      const padX = Math.max(16, w * 0.055);
      const baseY = y + h - 18;
      ctx.font = '600 11px ui-monospace, "SF Mono", Menlo, monospace';
      if (labelLeft) {
        ctx.fillStyle = '#30d158';
        ctx.beginPath();
        ctx.arc(x + padX + 4, baseY - 3.5, 3.2, 0, TAU);
        ctx.fill();
        ctx.fillStyle = 'rgba(255, 255, 255, 0.90)';
        ctx.textAlign = 'left';
        ctx.fillText(labelLeft, x + padX + 14, baseY);
      }
      if (labelRight) {
        ctx.fillStyle = 'rgba(139, 233, 255, 0.92)';
        ctx.textAlign = 'right';
        ctx.fillText(labelRight, x + w - padX, baseY);
      }
    }
    ctx.restore();

    roundRectPath(ctx, x - 0.8, y - 0.8, w + 1.6, h + 1.6, radius + 0.8);
    const chroma = ctx.createLinearGradient(x, y, x + w, y + h);
    chroma.addColorStop(0, 'rgba(0, 229, 255, 0.55)');
    chroma.addColorStop(0.35, 'rgba(255, 255, 255, 0.08)');
    chroma.addColorStop(1, 'rgba(255, 69, 103, 0.42)');
    ctx.strokeStyle = chroma;
    ctx.lineWidth = 1.6;
    ctx.stroke();

    roundRectPath(ctx, x + 0.6, y + 0.6, w - 1.2, h - 1.2, radius - 0.5);
    const bevel = ctx.createLinearGradient(x, y, x, y + h);
    bevel.addColorStop(0, 'rgba(255, 255, 255, 0.68)');
    bevel.addColorStop(0.25, 'rgba(255, 255, 255, 0.14)');
    bevel.addColorStop(1, 'rgba(255, 255, 255, 0.40)');
    ctx.strokeStyle = bevel;
    ctx.lineWidth = 1.15;
    ctx.stroke();
    ctx.restore();
  }

  // --------------------------------------------------------------------------
  // HERO STAGE — WebGL2 GPU Real Shared HyperBlur Liquid Glass
  // --------------------------------------------------------------------------
  class HeroStage {
    constructor(canvas) {
      this.canvas = canvas;
      this.hintEl = document.getElementById('hero-drag-hint');
      this.w = 1280;
      this.h = 720;
      this.dpr = 1;

      this.lensX = 0.5;
      this.lensY = 0.62;
      this.targetX = 0.5;
      this.targetY = 0.62;
      this.dragging = false;
      this.userMoved = false;
      this.visible = true;

      this.gl = canvas.getContext('webgl2', {
        alpha: false,
        antialias: false,
        depth: false,
        stencil: false,
        powerPreference: 'high-performance',
      });
      this.ctx2d = this.gl ? null : canvas.getContext('2d');
      this.gpuReady = false;

      if (this.gl) this.initGL();
      this.resize();
      this.bindEvents();
    }

    initGL() {
      const gl = this.gl;
      this.vao = gl.createVertexArray();
      this.progDown = createProgram(gl, VS_FULLSCREEN, FS_DOWNSAMPLE);
      this.progRes = createProgram(gl, VS_FULLSCREEN, FS_RESIDUAL_EMA);
      this.progHero = createProgram(gl, VS_FULLSCREEN, FS_HERO_GLASS);
      if (!this.progDown || !this.progRes || !this.progHero) {
        this.gl = null;
        this.ctx2d = this.canvas.getContext('2d');
        return;
      }
      this.uHero = {
        sharp: gl.getUniformLocation(this.progHero, 'uSharp'),
        coarse: gl.getUniformLocation(this.progHero, 'uCoarse'),
        viewport: gl.getUniformLocation(this.progHero, 'uViewport'),
        coarseSize: gl.getUniformLocation(this.progHero, 'uCoarseSize'),
        cover: gl.getUniformLocation(this.progHero, 'uCover'),
        lensRect: gl.getUniformLocation(this.progHero, 'uLensRect'),
        radius: gl.getUniformLocation(this.progHero, 'uRadius'),
      };
      this.coarseW = 54;
      this.coarseH = 30;
      this.fboA = createFBO(gl, this.coarseW, this.coarseH);
      this.fboB = createFBO(gl, this.coarseW, this.coarseH);
    }

    uploadAssets() {
      if (!this.gl || !Assets.tokyo) return;
      const gl = this.gl;
      this.sharpTex = createTextureFromImage(gl, Assets.tokyo);
      this.imgW = Assets.tokyo.naturalWidth;
      this.imgH = Assets.tokyo.naturalHeight;

      // Pre-compute the 31.9 KiB-equivalent coarse HyperBlur field ONCE on GPU!
      gl.bindVertexArray(this.vao);
      gl.viewport(0, 0, this.coarseW, this.coarseH);

      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fboA.fb);
      gl.useProgram(this.progDown);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.sharpTex);
      gl.uniform1i(gl.getUniformLocation(this.progDown, 'uSrc'), 0);
      gl.uniform2f(gl.getUniformLocation(this.progDown, 'uCoarseSize'), this.coarseW, this.coarseH);
      gl.uniform4f(gl.getUniformLocation(this.progDown, 'uUvBounds'), 0, 0, 1, 1);
      gl.uniform1i(gl.getUniformLocation(this.progDown, 'uMode'), 2); // Complementary positions
      gl.uniform1f(gl.getUniformLocation(this.progDown, 'uPhase'), 0.0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fboB.fb);
      gl.useProgram(this.progRes);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.fboA.tex);
      gl.uniform1i(gl.getUniformLocation(this.progRes, 'uCoarse'), 0);
      gl.uniform1i(gl.getUniformLocation(this.progRes, 'uHist'), 0);
      gl.uniform2f(gl.getUniformLocation(this.progRes, 'uCoarseSize'), this.coarseW, this.coarseH);
      gl.uniform2f(gl.getUniformLocation(this.progRes, 'uShiftCells'), 0, 0);
      gl.uniform1f(gl.getUniformLocation(this.progRes, 'uSigmaRes'), 1.35);
      gl.uniform1i(gl.getUniformLocation(this.progRes, 'uUseTemporal'), 0);
      gl.uniform1i(gl.getUniformLocation(this.progRes, 'uHasHist'), 0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      this.gpuReady = true;
    }

    resize() {
      const rect = this.canvas.getBoundingClientRect();
      this.dpr = Math.min(window.devicePixelRatio || 1, 2);
      this.w = Math.max(1, rect.width);
      this.h = Math.max(1, rect.height);
      this.canvas.width = Math.round(this.w * this.dpr);
      this.canvas.height = Math.round(this.h * this.dpr);
    }

    bindEvents() {
      const toNorm = (e) => {
        const rect = this.canvas.getBoundingClientRect();
        return {
          nx: clamp((e.clientX - rect.left) / rect.width, 0.14, 0.86),
          ny: clamp((e.clientY - rect.top) / rect.height, 0.22, 0.84),
        };
      };

      this.canvas.addEventListener('pointerdown', (e) => {
        this.dragging = true;
        this.userMoved = true;
        if (this.hintEl) this.hintEl.classList.add('hidden');
        this.canvas.setPointerCapture(e.pointerId);
        const { nx, ny } = toNorm(e);
        this.targetX = nx;
        this.targetY = ny;
      });

      this.canvas.addEventListener('pointermove', (e) => {
        if (!this.dragging) return;
        const { nx, ny } = toNorm(e);
        this.targetX = nx;
        this.targetY = ny;
      });

      const endDrag = () => { this.dragging = false; };
      this.canvas.addEventListener('pointerup', endDrag);
      this.canvas.addEventListener('pointercancel', endDrag);
    }

    render(timeSec) {
      if (!this.visible) return;

      if (!this.userMoved) {
        this.targetX = 0.5 + Math.sin(timeSec * 0.45) * 0.20;
        this.targetY = 0.64 + Math.sin(timeSec * 0.9) * 0.065;
      }

      const ease = this.dragging ? 0.45 : 0.08;
      this.lensX += (this.targetX - this.lensX) * ease;
      this.lensY += (this.targetY - this.lensY) * ease;

      const lensW = clamp(this.w * 0.30, 260, 420);
      const lensH = clamp(lensW * 0.54, 150, 228);
      const bob = (this.userMoved && !this.dragging) ? Math.sin(timeSec * 1.6) * 3 : 0;
      const cx = this.lensX * this.w;
      const cy = this.lensY * this.h + bob;

      if (this.gl && this.gpuReady) {
        const gl = this.gl;
        const pw = this.canvas.width;
        const ph = this.canvas.height;
        const rect = coverRect(this.imgW, this.imgH, this.w, this.h);
        const sx = this.w / rect.dw;
        const sy = this.h / rect.dh;
        const ox = -rect.dx / rect.dw;
        const oy = -rect.dy / rect.dh;

        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.viewport(0, 0, pw, ph);
        gl.useProgram(this.progHero);
        gl.bindVertexArray(this.vao);

        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, this.sharpTex);
        gl.uniform1i(this.uHero.sharp, 0);

        gl.activeTexture(gl.TEXTURE1);
        gl.bindTexture(gl.TEXTURE_2D, this.fboB.tex);
        gl.uniform1i(this.uHero.coarse, 1);

        gl.uniform2f(this.uHero.viewport, this.w, this.h);
        gl.uniform2f(this.uHero.coarseSize, this.coarseW, this.coarseH);
        gl.uniform4f(this.uHero.cover, sx, sy, ox, oy);
        gl.uniform4f(this.uHero.lensRect, cx, cy, lensW * 0.5, lensH * 0.5);
        gl.uniform1f(this.uHero.radius, 32.0);

        gl.drawArrays(gl.TRIANGLES, 0, 3);
        return;
      }

      // 2D Canvas fallback (zero shadowBlur)
      if (!this.ctx2d) return;
      const ctx = this.ctx2d;
      ctx.save();
      ctx.scale(this.dpr, this.dpr);
      ctx.fillStyle = '#000000';
      ctx.fillRect(0, 0, this.w, this.h);
      let imgRect = { dx: 0, dy: 0, dw: this.w, dh: this.h };
      if (Assets.tokyo) {
        imgRect = coverRect(Assets.tokyo.naturalWidth, Assets.tokyo.naturalHeight, this.w, this.h);
        ctx.drawImage(Assets.tokyo, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
      }
      drawLiquidGlassPanel2D(
        ctx, cx - lensW * 0.5, cy - lensH * 0.5, lensW, lensH, 32,
        Assets.tokyoFrost, imgRect, 'LIQUID GLASS', 'Preview', 1
      );
      ctx.restore();
    }
  }

  // --------------------------------------------------------------------------
  // STICKY 6-CHAPTER SCROLLYTELLING ENGINE (Show -> Arrow Callout -> Dismiss)
  // --------------------------------------------------------------------------
  const CHAPTER_COUNT = 6;

  const BN_ANGLES = [
    0.18, 1.07, 0.54, 1.38, 0.81,
    1.29, 0.37, 0.92, 0.14, 1.46,
    0.66, 1.42, 0.23, 1.12, 0.49,
  ];

  const CALLOUT_THEMES = {
    cyan: {
      stroke: '#38bdf8',
      glow: 'rgba(56, 189, 248, 0.26)',
      border: 'rgba(56, 189, 248, 0.48)',
      sub: '#9be7ff',
    },
    coral: {
      stroke: '#ff5274',
      glow: 'rgba(255, 69, 103, 0.26)',
      border: 'rgba(255, 82, 116, 0.52)',
      sub: '#ff9eb1',
    },
    gold: {
      stroke: '#ffbd2e',
      glow: 'rgba(255, 189, 46, 0.26)',
      border: 'rgba(255, 189, 46, 0.50)',
      sub: '#ffe08a',
    },
    emerald: {
      stroke: '#30d158',
      glow: 'rgba(48, 209, 88, 0.26)',
      border: 'rgba(48, 209, 88, 0.50)',
      sub: '#8ff0a4',
    },
  };

  function beatEnvelope(t, t0, t1) {
    if (t <= t0 || t >= t1) return null;
    const u = (t - t0) / (t1 - t0);
    const inDraw = smoothstep(0.0, 0.24, u);
    const inText = smoothstep(0.05, 0.28, u);
    const outAll = 1 - smoothstep(0.78, 1.0, u);
    const drawT = easeOutCubic(inDraw) * easeInOutCubic(outAll);
    const alpha = inText * outAll;
    const yOff = (1 - easeOutCubic(inText)) * 8 - (1 - outAll) * 6;
    if (alpha < 0.01 && drawT < 0.01) return null;
    return { alpha, drawT, yOff, u };
  }

  class StoryStage {
    constructor(canvas, trackEl) {
      this.canvas = canvas;
      this.ctx = canvas.getContext('2d', { alpha: false });
      this.trackEl = trackEl;
      this.railDots = Array.from(document.querySelectorAll('.rail-dot'));

      this.w = 1280;
      this.h = 720;
      this.dpr = 1;
      this.trackTop = 0;
      this.scrollable = 1;
      this.targetP = 0;
      this.smoothP = 0;
      this.activeChapter = -1;
      this.visible = false;

      this.resize();
      this.bindEvents();
    }

    measureTrack() {
      const rect = this.trackEl.getBoundingClientRect();
      this.trackTop = rect.top + window.scrollY;
      this.scrollable = Math.max(1, this.trackEl.offsetHeight - window.innerHeight);
      this.updateScrollFromY(window.scrollY);
    }

    updateScrollFromY(scrollY) {
      const rel = scrollY - this.trackTop;
      this.targetP = clamp(rel / this.scrollable, 0, 1);
      this.visible = rel > -window.innerHeight - 150 && rel < this.scrollable + window.innerHeight + 150;
    }

    resize() {
      const rect = this.canvas.getBoundingClientRect();
      // Cap 2D vector canvas DPR at 1.5 for crisp visuals + 44% less fillrate
      this.dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      this.w = Math.max(1, rect.width);
      this.h = Math.max(1, rect.height);
      this.canvas.width = Math.round(this.w * this.dpr);
      this.canvas.height = Math.round(this.h * this.dpr);
      this.measureTrack();
    }

    bindEvents() {
      window.addEventListener('scroll', () => {
        this.updateScrollFromY(window.scrollY);
      }, { passive: true });

      this.railDots.forEach((btn) => {
        btn.addEventListener('click', () => {
          const ch = Number(btn.dataset.chapter);
          const destP = (ch + 0.30) / CHAPTER_COUNT;
          window.scrollTo({
            top: this.trackTop + destP * this.scrollable,
            behavior: 'smooth',
          });
        });
      });
    }

    setActiveChapter(idx) {
      if (idx === this.activeChapter) return;
      this.activeChapter = idx;
      this.railDots.forEach((dot, i) => {
        dot.classList.toggle('active', i === idx);
      });
    }

    getPatchRGB(gx, gy) {
      const p = Assets.fallbackPatch;
      if (!p) return [40, 180, 255];
      const cx = clamp(Math.floor(gx), 0, p.w - 1);
      const cy = clamp(Math.floor(gy), 0, p.h - 1);
      const idx = (cy * p.w + cx) * 3;
      return [p.data[idx], p.data[idx + 1], p.data[idx + 2]];
    }

    // Minimal curved pointer arrow + few-word callout pill (zero shadowBlur)
    drawArrowCallout(ctx, opts) {
      const { targetX, targetY, boxX, boxY, text, sub = '', accent = 'cyan', env, curve = 1, timeSec = 0 } = opts;
      if (!env) return;
      const { alpha, drawT, yOff } = env;
      const theme = CALLOUT_THEMES[accent] || CALLOUT_THEMES.cyan;
      const compact = this.w < 720;

      const mainFont = `600 ${compact ? 15 : 18.5}px -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif`;
      const subFont = `500 ${compact ? 11.5 : 13}px -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif`;

      ctx.save();
      ctx.font = mainFont;
      const mainW = ctx.measureText(text).width;
      let subW = 0;
      if (sub) {
        ctx.font = subFont;
        subW = ctx.measureText(sub).width;
      }

      const padX = compact ? 16 : 20;
      const padY = compact ? 11 : 13;
      const dotGap = 14;
      const boxW = Math.min(this.w - 48, Math.max(mainW, subW) + padX * 2 + dotGap);
      const boxH = sub ? (compact ? 54 : 62) : (compact ? 40 : 46);

      const safeLeft = 24;
      const safeRight = this.w - (compact ? 24 : 58);
      const safeTop = 84;
      const safeBottom = this.h - 28;

      const rx = clamp(boxX - boxW * 0.5, safeLeft, Math.max(safeLeft, safeRight - boxW));
      const ry = clamp(boxY - boxH * 0.5, safeTop, Math.max(safeTop, safeBottom - boxH)) + yOff;
      const bcx = rx + boxW * 0.5;
      const bcy = ry + boxH * 0.5;

      // Pick the cleanest edge on the pill facing the target
      const dxFull = targetX - bcx;
      const dyFull = targetY - bcy;
      let sx = bcx;
      let sy = bcy;
      if (Math.abs(dxFull) / (boxW * 0.5 + 1) > Math.abs(dyFull) / (boxH * 0.5 + 1)) {
        sx = dxFull >= 0 ? rx + boxW + 8 : rx - 8;
        sy = bcy + clamp(dyFull * 0.22, -boxH * 0.24, boxH * 0.24);
      } else {
        sx = bcx + clamp(dxFull * 0.24, -boxW * 0.26, boxW * 0.26);
        sy = dyFull >= 0 ? ry + boxH + 8 : ry - 8;
      }

      // Stop arrow tip 11px before target dot so the pin stays crisp
      const vx = targetX - sx;
      const vy = targetY - sy;
      const dist = Math.hypot(vx, vy);

      if (dist > 26 && drawT > 0.02) {
        const stop = Math.min(11, dist * 0.25);
        const ex = targetX - (vx / dist) * stop;
        const ey = targetY - (vy / dist) * stop;

        // Gentle organic quadratic curve perpendicular to chord
        const mx = (sx + ex) * 0.5;
        const my = (sy + ey) * 0.5;
        const nx = -(ey - sy) / dist;
        const ny = (ex - sx) / dist;
        const bend = clamp(dist * 0.16, 16, 54) * curve;
        const cpx = mx + nx * bend;
        const cpy = my + ny * bend;

        const steps = 26;
        const evalQ = (u) => {
          const inv = 1 - u;
          return [
            inv * inv * sx + 2 * inv * u * cpx + u * u * ex,
            inv * inv * sy + 2 * inv * u * cpy + u * u * ey,
          ];
        };

        // Dark high-contrast casing + soft glow + crisp colored arrow shaft
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        for (let i = 0; i <= steps; i++) {
          const u = (i / steps) * drawT;
          const [px, py] = evalQ(u);
          if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
        }
        ctx.globalAlpha = Math.min(1, drawT * 1.4);
        ctx.strokeStyle = 'rgba(3, 6, 14, 0.76)';
        ctx.lineWidth = 6.2;
        ctx.stroke();

        ctx.strokeStyle = theme.glow;
        ctx.lineWidth = 8.5;
        ctx.stroke();

        ctx.strokeStyle = theme.stroke;
        ctx.lineWidth = 2.25;
        ctx.stroke();

        // Crisp open chevron arrowhead at live tip (with dark backing)
        const [tipX, tipY] = evalQ(drawT);
        const [prevX, prevY] = evalQ(Math.max(0, drawT - 0.06));
        const ang = Math.atan2(tipY - prevY, tipX - prevX);
        const headLen = 10;
        const spread = 0.52;

        ctx.beginPath();
        ctx.moveTo(tipX - Math.cos(ang - spread) * headLen, tipY - Math.sin(ang - spread) * headLen);
        ctx.lineTo(tipX, tipY);
        ctx.lineTo(tipX - Math.cos(ang + spread) * headLen, tipY - Math.sin(ang + spread) * headLen);
        ctx.strokeStyle = 'rgba(3, 6, 14, 0.78)';
        ctx.lineWidth = 5.4;
        ctx.stroke();
        ctx.strokeStyle = theme.stroke;
        ctx.lineWidth = 2.3;
        ctx.stroke();

        // Subtle pulsing pin ring right on the visual element
        const pinAlpha = smoothstep(0.55, 1.0, drawT);
        if (pinAlpha > 0.01) {
          const pulse = 1 + 0.22 * Math.sin(timeSec * 4.5);
          ctx.globalAlpha = pinAlpha;
          ctx.beginPath();
          ctx.arc(targetX, targetY, 9.5 * pulse, 0, TAU);
          ctx.fillStyle = theme.glow;
          ctx.fill();

          ctx.beginPath();
          ctx.arc(targetX, targetY, 5.2, 0, TAU);
          ctx.fillStyle = 'rgba(3, 6, 14, 0.80)';
          ctx.fill();

          ctx.beginPath();
          ctx.arc(targetX, targetY, 3.6, 0, TAU);
          ctx.fillStyle = theme.stroke;
          ctx.fill();
        }
      }

      // Floating minimal pill container
      ctx.globalAlpha = alpha;
      roundRectPath(ctx, rx - 3, ry + 5, boxW + 6, boxH + 4, 17);
      ctx.fillStyle = 'rgba(0, 0, 0, 0.34)';
      ctx.fill();

      roundRectPath(ctx, rx, ry, boxW, boxH, 14);
      ctx.fillStyle = 'rgba(8, 12, 22, 0.88)';
      ctx.fill();
      ctx.strokeStyle = theme.border;
      ctx.lineWidth = 1.25;
      ctx.stroke();

      // Small accent indicator dot inside left edge of pill
      const dotX = rx + padX * 0.72;
      const dotY = sub ? ry + padY + 9 : ry + boxH * 0.5;
      ctx.beginPath();
      ctx.arc(dotX, dotY, 3.5, 0, TAU);
      ctx.fillStyle = theme.stroke;
      ctx.fill();

      // Crisp 1-line primary phrase (+ optional ultra-short subline)
      const textX = rx + padX + dotGap - 2;
      ctx.textAlign = 'left';
      ctx.textBaseline = 'middle';
      ctx.font = mainFont;
      ctx.fillStyle = '#ffffff';
      ctx.fillText(text, textX, sub ? ry + padY + 9 : ry + boxH * 0.5 + 0.5);

      if (sub) {
        ctx.font = subFont;
        ctx.fillStyle = theme.sub;
        ctx.fillText(sub, textX, ry + padY + (compact ? 29 : 33));
      }

      ctx.restore();
    }

    drawZoomedTokyo(ctx, zoom, gridAlpha, crispness) {
      const W = this.w;
      const H = this.h;
      if (!Assets.tokyo) return { cellPx: 36, originX: 0, originY: 0 };

      const img = Assets.tokyo;
      const base = coverRect(img.naturalWidth, img.naturalHeight, W, H);
      const fx = base.dx + base.dw * FOCUS_U;
      const fy = base.dy + base.dh * FOCUS_V;

      const dw = base.dw * zoom;
      const dh = base.dh * zoom;
      const dx = W * 0.5 - (fx - base.dx) * zoom;
      const dy = H * 0.5 - (fy - base.dy) * zoom;

      const sx = clamp((-dx / dw) * img.naturalWidth, 0, img.naturalWidth - 1);
      const sy = clamp((-dy / dh) * img.naturalHeight, 0, img.naturalHeight - 1);
      const sw = clamp((W / dw) * img.naturalWidth, 1, img.naturalWidth - sx);
      const sh = clamp((H / dh) * img.naturalHeight, 1, img.naturalHeight - sy);

      const dstX = dx + (sx / img.naturalWidth) * dw;
      const dstY = dy + (sy / img.naturalHeight) * dh;
      const dstW = (sw / img.naturalWidth) * dw;
      const dstH = (sh / img.naturalHeight) * dh;

      ctx.save();
      ctx.imageSmoothingEnabled = crispness < 0.5;
      ctx.drawImage(img, sx, sy, sw, sh, dstX, dstY, dstW, dstH);
      ctx.restore();

      const cellPx = dw / img.naturalWidth;
      const originX = ((dx % cellPx) + cellPx) % cellPx;
      const originY = ((dy % cellPx) + cellPx) % cellPx;

      if (gridAlpha > 0.01 && cellPx >= 8) {
        ctx.save();
        ctx.strokeStyle = `rgba(4, 7, 14, ${0.72 * gridAlpha})`;
        ctx.lineWidth = Math.min(2.2, Math.max(1, cellPx * 0.055));
        ctx.beginPath();
        for (let x = originX; x < W; x += cellPx) {
          ctx.moveTo(x, 0);
          ctx.lineTo(x, H);
        }
        for (let y = originY; y < H; y += cellPx) {
          ctx.moveTo(0, y);
          ctx.lineTo(W, y);
        }
        ctx.stroke();

        if (cellPx >= 24) {
          ctx.strokeStyle = `rgba(255, 255, 255, ${0.12 * gridAlpha})`;
          ctx.lineWidth = 1;
          ctx.beginPath();
          for (let x = originX + 1.5; x < W; x += cellPx) {
            ctx.moveTo(x, 0);
            ctx.lineTo(x, H);
          }
          ctx.stroke();
        }
        ctx.restore();
      }

      return { cellPx, originX, originY, dx, dy, dw, dh };
    }

    // CHAPTER 1: Zoom Into the Photo -> Individual Luminous Pixels
    renderChapter1(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      const zoom = Math.pow(38, easeInOutCubic(t));
      const gridAlpha = smoothstep(0.42, 0.85, t);
      const crisp = smoothstep(0.48, 0.65, t);

      const grid = this.drawZoomedTokyo(ctx, zoom, gridAlpha, crisp);

      const reticleAlpha = (1 - smoothstep(0.44, 0.60, t)) * smoothstep(0.02, 0.14, t);
      const reticleSize = lerp(190, 74, easeOutCubic(clamp(t * 1.8, 0, 1)));
      const half = reticleSize * 0.5;

      if (reticleAlpha > 0.01) {
        const cx = W * 0.5;
        const cy = H * 0.5;
        const brk = 18;

        ctx.save();
        const corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]];
        for (let pass = 0; pass < 2; pass++) {
          ctx.strokeStyle = pass === 0
            ? `rgba(0, 229, 255, ${0.26 * reticleAlpha})`
            : `rgba(0, 229, 255, ${0.95 * reticleAlpha})`;
          ctx.lineWidth = pass === 0 ? 6 : 2;
          ctx.beginPath();
          for (let i = 0; i < 4; i++) {
            const [sx, sy] = corners[i];
            ctx.moveTo(cx + sx * half, cy + sy * (half - brk));
            ctx.lineTo(cx + sx * half, cy + sy * half);
            ctx.lineTo(cx + sx * (half - brk), cy + sy * half);
          }
          ctx.stroke();
        }
        ctx.restore();
      }

      // Beat 1: Reticle locks on -> arrow points to neon edge
      const env1 = beatEnvelope(t, 0.16, 0.52);
      if (env1) {
        this.drawArrowCallout(ctx, {
          targetX: W * 0.5 + half,
          targetY: H * 0.5 - half * 0.6,
          boxX: W * 0.5 + Math.min(270, W * 0.25),
          boxY: H * 0.30,
          text: '8.3 million pixels in one 4K frame.',
          accent: 'cyan',
          env: env1,
          curve: -1,
          timeSec,
        });
      }

      const subAlpha = smoothstep(0.64, 0.84, t);
      if (subAlpha > 0.01 && grid.cellPx > 20) {
        const colIdx = Math.round((W * 0.5 - grid.originX) / grid.cellPx);
        const rowIdx = Math.round((H * 0.5 - grid.originY) / grid.cellPx);
        const px = grid.originX + colIdx * grid.cellPx;
        const py = grid.originY + rowIdx * grid.cellPx;
        const s = grid.cellPx;

        ctx.save();
        ctx.strokeStyle = `rgba(0, 229, 255, ${0.38 * subAlpha})`;
        ctx.lineWidth = 6;
        ctx.strokeRect(px, py, s, s);
        ctx.strokeStyle = `rgba(255, 255, 255, ${0.95 * subAlpha})`;
        ctx.lineWidth = 2;
        ctx.strokeRect(px + 1, py + 1, s - 2, s - 2);
        ctx.restore();

        // Beat 2: Arrow points straight to the highlighted single pixel
        const env2 = beatEnvelope(t, 0.66, 0.98);
        if (env2) {
          this.drawArrowCallout(ctx, {
            targetX: px + s * 0.5,
            targetY: py - 3,
            boxX: W * 0.5 + Math.min(210, W * 0.20),
            boxY: py - Math.min(130, H * 0.20),
            text: 'One pixel.',
            sub: 'Every blur starts right here.',
            accent: 'cyan',
            env: env2,
            curve: 1,
            timeSec,
          });
        }
      }
    }

    // CHAPTER 2: How Traditional Blur Works (The Bottleneck / Memory Wall)
    renderChapter2(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      const grid = this.drawZoomedTokyo(ctx, 38, 1.0, 1.0);
      const s = grid.cellPx;

      ctx.fillStyle = `rgba(4, 7, 14, ${lerp(0.28, 0.54, smoothstep(0.0, 0.25, t))})`;
      ctx.fillRect(0, 0, W, H);

      const cols = Math.ceil(W / s);
      const rows = Math.ceil(H / s);
      const baseCol = Math.floor(cols * 0.5);
      const baseRow = Math.floor(rows * 0.54);

      let activeCol = baseCol;
      let activeRow = baseRow;
      let sweepProgress = 1;
      let showOverlap = false;
      let speedPhase = 0;

      if (t < 0.44) {
        sweepProgress = smoothstep(0.02, 0.22, t);
      } else if (t < 0.72) {
        const stepT = smoothstep(0.44, 0.54, t);
        activeCol = baseCol + (stepT > 0.35 ? 1 : 0);
        showOverlap = stepT > 0.35;
      } else {
        speedPhase = smoothstep(0.72, 1.0, t);
        const stepIndex = Math.floor(timeSec * lerp(8, 48, speedPhase) + speedPhase * 120);
        activeCol = baseCol - 4 + (stepIndex % 9);
        activeRow = baseRow - 2 + (Math.floor(stepIndex / 9) % 5);
      }

      const cx = grid.originX + (activeCol + 0.5) * s;
      const cy = grid.originY + (activeRow + 0.5) * s;
      const radiusCells = 3.5;
      const radPx = radiusCells * s * easeOutCubic(sweepProgress);

      const prevX = grid.originX + (baseCol + 0.5) * s;
      const prevY = grid.originY + (baseRow + 0.5) * s;

      if (showOverlap) {
        ctx.save();
        ctx.beginPath();
        ctx.arc(prevX, prevY, radiusCells * s, 0, TAU);
        ctx.fillStyle = 'rgba(255, 189, 46, 0.14)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255, 189, 46, 0.65)';
        ctx.setLineDash([5, 5]);
        ctx.lineWidth = 1.8;
        ctx.stroke();
        ctx.restore();
      }

      if (radPx > 4) {
        ctx.save();
        const discGrad = ctx.createRadialGradient(cx, cy, s * 0.3, cx, cy, radPx);
        discGrad.addColorStop(0, 'rgba(255, 69, 103, 0.28)');
        discGrad.addColorStop(0.75, 'rgba(255, 69, 103, 0.10)');
        discGrad.addColorStop(1, 'rgba(255, 69, 103, 0.02)');
        ctx.beginPath();
        ctx.arc(cx, cy, radPx, 0, TAU);
        ctx.fillStyle = discGrad;
        ctx.fill();

        ctx.strokeStyle = 'rgba(255, 69, 103, 0.25)';
        ctx.lineWidth = 7;
        ctx.stroke();
        ctx.strokeStyle = 'rgba(255, 90, 120, 0.88)';
        ctx.lineWidth = 2;
        ctx.stroke();

        let sumR = 0, sumG = 0, sumB = 0, cnt = 0;
        const maxD = Math.ceil(radiusCells);
        const lineAlpha = lerp(0.45, 0.22, speedPhase);

        ctx.strokeStyle = `rgba(255, 120, 150, ${lineAlpha})`;
        ctx.lineWidth = 1.15;
        ctx.beginPath();
        const droplets = [];
        for (let dy = -maxD; dy <= maxD; dy++) {
          for (let dx = -maxD; dx <= maxD; dx++) {
            const dist = Math.hypot(dx, dy);
            if (dist === 0 || dist > radiusCells * sweepProgress) continue;
            const nx = grid.originX + (activeCol + dx + 0.5) * s;
            const ny = grid.originY + (activeRow + dy + 0.5) * s;
            const rgb = this.getPatchRGB(20 + dx, 13 + dy);
            sumR += rgb[0]; sumG += rgb[1]; sumB += rgb[2]; cnt++;

            ctx.moveTo(nx, ny);
            ctx.lineTo(cx, cy);
            const flow = (timeSec * (1.6 + speedPhase * 3.5) + dist * 0.22) % 1;
            droplets.push([lerp(nx, cx, flow), lerp(ny, cy, flow), rgb]);
          }
        }
        ctx.stroke();

        for (let i = 0; i < droplets.length; i++) {
          const [px, py, rgb] = droplets[i];
          ctx.fillStyle = `rgb(${rgb[0]},${rgb[1]},${rgb[2]})`;
          ctx.fillRect(px - 2, py - 2, 4, 4);
        }

        const avgR = cnt > 0 ? Math.round(sumR / cnt) : 90;
        const avgG = cnt > 0 ? Math.round(sumG / cnt) : 200;
        const avgB = cnt > 0 ? Math.round(sumB / cnt) : 255;

        roundRectPath(ctx, cx - s * 0.54, cy - s * 0.54, s * 1.08, s * 1.08, 9);
        ctx.fillStyle = `rgba(${avgR}, ${avgG}, ${avgB}, 0.28)`;
        ctx.fill();

        roundRectPath(ctx, cx - s * 0.46, cy - s * 0.46, s * 0.92, s * 0.92, 6);
        ctx.fillStyle = `rgb(${avgR}, ${avgG}, ${avgB})`;
        ctx.fill();
        ctx.strokeStyle = '#ffffff';
        ctx.lineWidth = 2.2;
        ctx.stroke();
        ctx.restore();
      }

      // Beat 1: Red gather circle expands -> arrow points to gather radius
      const env1 = beatEnvelope(t, 0.14, 0.43);
      if (env1) {
        this.drawArrowCallout(ctx, {
          targetX: cx + radPx * 0.72,
          targetY: cy - radPx * 0.68,
          boxX: Math.min(W * 0.76, cx + radPx + 180),
          boxY: Math.max(124, cy - radPx - 46),
          text: 'A wide kernel spans many pixels.',
          accent: 'coral',
          env: env1,
          curve: -1,
          timeSec,
        });
      }

      // Beat 2: Steps 1 pixel right -> arrow points to golden overlap ring
      const env2 = beatEnvelope(t, 0.48, 0.72);
      if (env2) {
        this.drawArrowCallout(ctx, {
          targetX: prevX - radiusCells * s * 0.70,
          targetY: prevY - radiusCells * s * 0.56,
          boxX: Math.max(W * 0.24, prevX - radiusCells * s - 160),
          boxY: Math.max(124, prevY - radiusCells * s - 46),
          text: 'Neighboring windows overlap.',
          accent: 'gold',
          env: env2,
          curve: 1,
          timeSec,
        });
      }

      // Beat 3: Rapid scanning across grid -> arrow points at moving red cursor
      const env3 = beatEnvelope(t, 0.76, 0.98);
      if (env3) {
        this.drawArrowCallout(ctx, {
          targetX: cx,
          targetY: cy - s * 0.65,
          boxX: W * 0.5,
          boxY: Math.max(118, H * 0.18),
          text: 'Shared work matters at 4K.',
          sub: 'Caches and sampling strategies matter too.',
          accent: 'coral',
          env: env3,
          curve: 1,
          timeSec,
        });
      }
    }

    // CHAPTER 3: Direct 32x32 Coarse Collapse -> 31.9 KiB
    renderChapter3(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      const pullT = easeInOutCubic(smoothstep(0.0, 0.34, t));
      const collapseT = easeInOutCubic(smoothstep(0.32, 0.66, t));
      const chipT = easeInOutCubic(smoothstep(0.64, 0.88, t));

      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      const fullW = Math.min(W * 0.72, H * 1.24);
      const fullH = fullW * (9 / 16);
      const targetW = clamp(W * 0.26, 220, 340);
      const targetH = targetW * (9 / 16);

      const frameW = lerp(W, lerp(fullW, targetW, chipT), pullT);
      const frameH = lerp(H, lerp(fullH, targetH, chipT), pullT);
      const frameX = (W - frameW) * 0.5;
      const frameY = (H - frameH) * 0.5 + lerp(0, lerp(34, 20, chipT), pullT);

      if (Assets.tokyo && collapseT < 0.92) {
        ctx.save();
        roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(0, 16, pullT));
        ctx.clip();
        ctx.globalAlpha = 1 - collapseT * 0.85;
        const zoom = lerp(38, 1.0, pullT);
        if (pullT < 0.85) {
          this.drawZoomedTokyo(ctx, zoom, 1 - pullT, 1 - pullT);
        } else {
          ctx.drawImage(Assets.tokyo, frameX, frameY, frameW, frameH);
        }
        ctx.restore();
      }

      if (chipT > 0.05) {
        const dieW = targetW * 1.56;
        const dieH = targetH * 1.72;
        const dieX = (W - dieW) * 0.5;
        const dieY = frameY + (frameH - dieH) * 0.5;

        ctx.save();
        ctx.globalAlpha = chipT;

        const glow = ctx.createRadialGradient(W * 0.5, frameY + frameH * 0.5, 20, W * 0.5, frameY + frameH * 0.5, dieW * 0.85);
        glow.addColorStop(0, 'rgba(0, 229, 255, 0.20)');
        glow.addColorStop(0.55, 'rgba(48, 209, 88, 0.08)');
        glow.addColorStop(1, 'rgba(0, 0, 0, 0)');
        ctx.fillStyle = glow;
        ctx.fillRect(dieX - 120, dieY - 120, dieW + 240, dieH + 240);

        roundRectPath(ctx, dieX, dieY, dieW, dieH, 26);
        ctx.fillStyle = 'rgba(11, 16, 26, 0.94)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(56, 189, 248, 0.42)';
        ctx.lineWidth = 1.5;
        ctx.stroke();

        ctx.strokeStyle = 'rgba(56, 189, 248, 0.20)';
        ctx.lineWidth = 1.2;
        ctx.beginPath();
        for (let i = 1; i <= 9; i++) {
          const px = dieX + (dieW * i) / 10;
          ctx.moveTo(px, dieY); ctx.lineTo(px, dieY - 14);
          ctx.moveTo(px, dieY + dieH); ctx.lineTo(px, dieY + dieH + 14);
        }
        ctx.stroke();
        ctx.restore();
      }

      const gridCols = 16;
      const gridRows = 9;
      const cellW = frameW / gridCols;
      const cellH = frameH / gridRows;
      const blockVisAlpha = smoothstep(0.14, 0.34, t);

      if (blockVisAlpha > 0.01) {
        ctx.save();
        if (Assets.tokyoCoarse && collapseT > 0.2) {
          ctx.save();
          roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(8, 12, chipT));
          ctx.clip();
          ctx.globalAlpha = collapseT * 0.88;
          ctx.imageSmoothingEnabled = false;
          ctx.drawImage(Assets.tokyoCoarse, frameX, frameY, frameW, frameH);
          ctx.restore();
        }

        const boxShrink = lerp(1.0, 0.86, collapseT);
        const bw = cellW * boxShrink;
        const bh = cellH * boxShrink;
        const rayIntensity = Math.sin(collapseT * Math.PI);
        const inset = lerp(0.45, 0.08, collapseT);

        ctx.strokeStyle = `rgba(56, 189, 248, ${(0.42 - 0.16 * chipT) * blockVisAlpha})`;
        ctx.lineWidth = chipT > 0.5 ? 0.8 : 1.1;
        ctx.beginPath();
        for (let r = 0; r < gridRows; r++) {
          const cy = frameY + (r + 0.5) * cellH;
          for (let c = 0; c < gridCols; c++) {
            const cx = frameX + (c + 0.5) * cellW;
            ctx.rect(cx - bw * 0.5, cy - bh * 0.5, bw, bh);
          }
        }
        ctx.stroke();

        if (rayIntensity > 0.04) {
          ctx.strokeStyle = `rgba(0, 229, 255, ${0.72 * rayIntensity})`;
          ctx.lineWidth = 1.15;
          ctx.beginPath();
          for (let r = 0; r < gridRows; r++) {
            const cy = frameY + (r + 0.5) * cellH;
            for (let c = 0; c < gridCols; c++) {
              const cx = frameX + (c + 0.5) * cellW;
              ctx.moveTo(cx - cellW * inset, cy - cellH * inset); ctx.lineTo(cx, cy);
              ctx.moveTo(cx + cellW * inset, cy - cellH * inset); ctx.lineTo(cx, cy);
              ctx.moveTo(cx + cellW * inset, cy + cellH * inset); ctx.lineTo(cx, cy);
              ctx.moveTo(cx - cellW * inset, cy + cellH * inset); ctx.lineTo(cx, cy);
            }
          }
          ctx.stroke();
        }

        if (collapseT > 0.15) {
          const dotR = lerp(1.2, Math.max(2.2, Math.min(cellW, cellH) * 0.16), collapseT);
          ctx.fillStyle = `rgba(139, 233, 255, ${collapseT * (0.85 + 0.15 * Math.sin(timeSec * 3.2))})`;
          ctx.beginPath();
          for (let r = 0; r < gridRows; r++) {
            const cy = frameY + (r + 0.5) * cellH;
            for (let c = 0; c < gridCols; c++) {
              const cx = frameX + (c + 0.5) * cellW;
              ctx.moveTo(cx + dotR, cy);
              ctx.arc(cx, cy, dotR, 0, TAU);
            }
          }
          ctx.fill();
        }

        roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(6, 12, chipT));
        ctx.strokeStyle = `rgba(0, 229, 255, ${lerp(0.35, 0.92, chipT)})`;
        ctx.lineWidth = 1.8;
        ctx.stroke();
        ctx.restore();
      }

      // Beat 1: Blocks implode -> arrow points directly at one collapsing 32x32 block
      const env1 = beatEnvelope(t, 0.28, 0.60);
      if (env1) {
        const tgtX = frameX + 11.5 * cellW;
        const tgtY = frameY + 2.5 * cellH;
        this.drawArrowCallout(ctx, {
          targetX: tgtX,
          targetY: tgtY,
          boxX: Math.min(W * 0.72, tgtX + 120),
          boxY: Math.max(114, frameY - 46),
          text: 'Each 32×32 block collapses to 1 cell.',
          accent: 'cyan',
          env: env1,
          curve: -1,
          timeSec,
        });
      }

      // Beat 2: Grid shrinks inside GPU L1 cache die -> arrow points straight at it
      const env2 = beatEnvelope(t, 0.70, 0.98);
      if (env2) {
        this.drawArrowCallout(ctx, {
          targetX: frameX + 18,
          targetY: frameY + 14,
          boxX: Math.max(W * 0.28, frameX - 90),
          boxY: Math.max(122, frameY - 120),
          text: 'A 120 × 68 field uses 31.9 KiB.',
          sub: 'One RGBA8 texture at a stride of 32.',
          accent: 'emerald',
          env: env2,
          curve: 1,
          timeSec,
        });
      }
    }

    // CHAPTER 4: Legacy rotated crosses (BN-RC4)
    renderChapter4(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      const morph = easeInOutCubic(smoothstep(0.40, 0.64, t));
      const gridCols = 5;
      const gridRows = 3;
      const cellSize = Math.min(W * 0.145, H * 0.20, 152);
      const gridW = gridCols * cellSize;
      const gridH = gridRows * cellSize;
      const startX = (W - gridW) * 0.5;
      const startY = (H - gridH) * 0.5 + 16;

      const drift = timeSec * 18;
      ctx.save();
      roundRectPath(ctx, startX - 20, startY - 20, gridW + 40, gridH + 40, 22);
      ctx.clip();
      ctx.fillStyle = '#070b14';
      ctx.fillRect(startX - 20, startY - 20, gridW + 40, gridH + 40);

      const stripePeriod = cellSize * 0.5;
      const stripeAlpha = lerp(0.28, 0.18, morph);
      for (let x = startX - 80; x < startX + gridW + 80; x += stripePeriod) {
        const sx = x + (drift % stripePeriod);
        ctx.fillStyle = `rgba(56, 189, 248, ${stripeAlpha * 0.65})`;
        ctx.fillRect(sx, startY - 20, stripePeriod * 0.24, gridH + 40);
      }
      ctx.restore();

      const tapR = cellSize * 0.29;
      let heroTapX = W * 0.5;
      let heroTapY = H * 0.5;

      for (let r = 0; r < gridRows; r++) {
        for (let c = 0; c < gridCols; c++) {
          const idx = r * gridCols + c;
          const x0 = startX + c * cellSize;
          const y0 = startY + r * cellSize;
          const cx = x0 + cellSize * 0.5;
          const cy = y0 + cellSize * 0.5;
          const isHero = r === 1 && c === 2;

          const rigidAngle = Math.PI * 0.25;
          const bnAngle = BN_ANGLES[idx % BN_ANGLES.length];
          const theta = lerp(rigidAngle, bnAngle, morph);

          const dirs = [
            [Math.cos(theta), Math.sin(theta)],
            [-Math.cos(theta), -Math.sin(theta)],
            [-Math.sin(theta), Math.cos(theta)],
            [Math.sin(theta), -Math.cos(theta)],
          ];

          let sampleSum = 0;
          const pts = dirs.map(([dx, dy]) => {
            const px = cx + dx * tapR;
            const py = cy + dy * tapR;
            const phase = ((px - drift) / stripePeriod) * TAU;
            const val = 0.5 + 0.5 * Math.cos(phase);
            sampleSum += val;
            return { px, py };
          });
          const aliasErr = Math.abs(sampleSum * 0.25 - 0.5) * 2 * (1 - morph);

          if (isHero) {
            // Pick upper tap point for clean arrow targeting
            let best = pts[0];
            for (let k = 1; k < 4; k++) {
              if (pts[k].py < best.py) best = pts[k];
            }
            heroTapX = best.px;
            heroTapY = best.py;
          }

          roundRectPath(ctx, x0 + 4, y0 + 4, cellSize - 8, cellSize - 8, 12);
          if (morph < 0.99) {
            ctx.fillStyle = `rgba(255, 69, 103, ${aliasErr * 0.42})`;
            ctx.fill();
          }
          ctx.fillStyle = `rgba(14, 24, 38, ${lerp(0.45, 0.62, morph)})`;
          ctx.fill();

          ctx.strokeStyle = isHero
            ? (morph > 0.5 ? 'rgba(0, 229, 255, 0.90)' : 'rgba(255, 90, 120, 0.85)')
            : 'rgba(255, 255, 255, 0.14)';
          ctx.lineWidth = isHero ? 2 : 1;
          ctx.stroke();

          ctx.strokeStyle = morph > 0.4
            ? `rgba(0, 229, 255, ${isHero ? 0.88 : 0.44 * morph})`
            : `rgba(255, 90, 120, ${0.32 * (1 - morph)})`;
          ctx.lineWidth = isHero ? 1.8 : 1.1;
          ctx.beginPath();
          ctx.moveTo(pts[0].px, pts[0].py); ctx.lineTo(pts[1].px, pts[1].py);
          ctx.moveTo(pts[2].px, pts[2].py); ctx.lineTo(pts[3].px, pts[3].py);
          ctx.stroke();

          if (isHero && morph > 0.15) {
            ctx.strokeStyle = `rgba(255, 189, 46, ${0.65 * morph})`;
            ctx.lineWidth = 1.4;
            ctx.beginPath();
            ctx.arc(cx, cy, tapR * 0.46, rigidAngle, theta, theta < rigidAngle);
            ctx.stroke();
          }

          const dotGlow = morph > 0.45 ? 'rgba(0, 229, 255, 0.22)' : 'rgba(255, 69, 103, 0.22)';
          for (let k = 0; k < 4; k++) {
            const pt = pts[k];
            const dotCol = morph > 0.45 ? (k < 2 ? '#00e5ff' : '#38bdf8') : '#ff5274';
            drawGlowDot(ctx, pt.px, pt.py, isHero ? 5.2 : 3.6, dotCol, dotGlow);
          }

          drawGlowDot(
            ctx, cx, cy, isHero ? 4.2 : 2.6,
            morph > 0.45 ? '#30d158' : 'rgba(255,255,255,0.45)',
            'rgba(48, 209, 88, 0.22)'
          );
        }
      }

      // Beat 1: Rigid 2x2 taps flash red on stripes
      const env1 = beatEnvelope(t, 0.10, 0.39);
      if (env1) {
        this.drawArrowCallout(ctx, {
          targetX: heroTapX,
          targetY: heroTapY,
          boxX: W * 0.29,
          boxY: Math.max(114, startY - 52),
          text: 'Rigid taps lock onto stripes and flicker.',
          accent: 'coral',
          env: env1,
          curve: 1,
          timeSec,
        });
      }

      // Beat 2: After taps rotate to blue-noise angles -> moire vanishes
      const env2 = beatEnvelope(t, 0.64, 0.96);
      if (env2) {
        this.drawArrowCallout(ctx, {
          targetX: heroTapX,
          targetY: heroTapY,
          boxX: W * 0.71,
          boxY: Math.max(114, startY - 52),
          text: 'Rotated taps break up some patterns.',
          sub: 'Four samples can still miss thin lines.',
          accent: 'emerald',
          env: env2,
          curve: -1,
          timeSec,
        });
      }
    }

    // CHAPTER 5: Temporal Golden-Ratio (T-BN-RC)
    renderChapter5(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      const compact = W < 860;
      const cellR = compact ? Math.min(W * 0.27, 120) : Math.min(W * 0.16, H * 0.25, 168);
      const cx = compact ? W * 0.5 : W * 0.35;
      const cy = compact ? H * 0.40 : H * 0.53;

      ctx.save();
      roundRectPath(ctx, cx - cellR - 36, cy - cellR - 36, (cellR + 36) * 2, (cellR + 36) * 2, 28);
      ctx.clip();
      ctx.fillStyle = '#080d18';
      ctx.fillRect(cx - cellR - 36, cy - cellR - 36, (cellR + 36) * 2, (cellR + 36) * 2);

      const driftX = timeSec * 46;
      for (let i = -4; i <= 10; i++) {
        const sx = cx - cellR - 60 + ((i * 54 + driftX) % (cellR * 2 + 160));
        ctx.fillStyle = (i % 2 === 0) ? 'rgba(255, 189, 46, 0.13)' : 'rgba(0, 229, 255, 0.14)';
        ctx.fillRect(sx, cy - cellR - 40, 14, (cellR + 40) * 2);
      }
      ctx.restore();

      ctx.save();
      roundRectPath(ctx, cx - cellR, cy - cellR, cellR * 2, cellR * 2, 22);
      ctx.fillStyle = 'rgba(10, 14, 24, 0.62)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(255, 189, 46, 0.42)';
      ctx.lineWidth = 1.6;
      ctx.stroke();

      const tapOrbit = cellR * 0.64;
      ctx.beginPath();
      ctx.arc(cx, cy, tapOrbit, 0, TAU);
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
      ctx.setLineDash([4, 6]);
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.setLineDash([]);

      const frameFloat = timeSec * 2.1 + t * 5.0;
      const currentFrame = Math.floor(frameFloat);
      const frac = easeOutCubic(frameFloat - currentFrame);

      const historyFrames = 5;
      for (let h = historyFrames - 1; h >= 0; h--) {
        const fIdx = currentFrame - h;
        const baseTheta = fIdx * GOLDEN_ANGLE;
        const nextTheta = (fIdx + 1) * GOLDEN_ANGLE;
        const theta = h === 0 ? lerp(baseTheta, nextTheta, frac) : baseTheta;

        const age = h === 0 ? 0 : (h + frac) / historyFrames;
        const alpha = h === 0 ? 1.0 : Math.pow(1 - age, 1.35) * 0.78;
        const rDot = h === 0 ? 6.2 : lerp(5.0, 2.8, age);

        const ux = Math.cos(theta) * tapOrbit;
        const uy = Math.sin(theta) * tapOrbit;
        const vx = -uy;
        const vy = ux;
        const pts = [
          [cx + ux, cy + uy],
          [cx - ux, cy - uy],
          [cx + vx, cy + vy],
          [cx - vx, cy - vy],
        ];

        ctx.strokeStyle = h === 0 ? 'rgba(255, 208, 92, 0.92)' : `rgba(255, 189, 46, ${alpha * 0.42})`;
        ctx.lineWidth = h === 0 ? 2.0 : 1.1;
        ctx.beginPath();
        ctx.moveTo(pts[0][0], pts[0][1]); ctx.lineTo(pts[1][0], pts[1][1]);
        ctx.moveTo(pts[2][0], pts[2][1]); ctx.lineTo(pts[3][0], pts[3][1]);
        ctx.stroke();

        if (h === 0) {
          ctx.strokeStyle = 'rgba(255, 189, 46, 0.42)';
          ctx.lineWidth = 2.4;
          for (let q = 0; q < 4; q++) {
            const a1 = baseTheta + q * Math.PI * 0.5;
            const a2 = theta + q * Math.PI * 0.5;
            ctx.beginPath();
            ctx.arc(cx, cy, tapOrbit, a1, a2);
            ctx.stroke();
          }
        }

        for (let i = 0; i < 4; i++) {
          const [px, py] = pts[i];
          if (h === 0) {
            drawGlowDot(ctx, px, py, rDot, '#ffe082', 'rgba(255, 189, 46, 0.28)');
          } else {
            ctx.beginPath();
            ctx.arc(px, py, rDot, 0, TAU);
            ctx.fillStyle = `rgba(255, 189, 46, ${alpha})`;
            ctx.fill();
          }
        }
      }

      drawGlowDot(ctx, cx, cy, 4.8, '#30d158', 'rgba(48, 209, 88, 0.26)');
      ctx.restore();

      const panelW = compact ? Math.min(W - 48, 360) : Math.min(W * 0.34, 380);
      const panelH = compact ? 132 : 204;
      const panelX = compact ? (W - panelW) * 0.5 : W * 0.56;
      const panelY = compact ? cy + cellR + 48 : cy - panelH * 0.5;

      const plotX = panelX + 20;
      const plotW = panelW - 40;
      const plotTopY = panelY + 24;
      const plotH = panelH - 48;
      const midY = plotTopY + plotH * 0.5;

      if (panelY + panelH < H - 24) {
        ctx.save();
        roundRectPath(ctx, panelX, panelY, panelW, panelH, 20);
        ctx.fillStyle = 'rgba(11, 15, 25, 0.90)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
        ctx.lineWidth = 1.2;
        ctx.stroke();

        ctx.strokeStyle = 'rgba(255, 255, 255, 0.08)';
        ctx.beginPath();
        ctx.moveTo(plotX, midY); ctx.lineTo(plotX + plotW, midY);
        ctx.stroke();

        // Jagged static shimmer line (coral)
        ctx.strokeStyle = 'rgba(255, 69, 103, 0.86)';
        ctx.lineWidth = 1.9;
        ctx.beginPath();
        for (let i = 0; i <= 60; i++) {
          const u = i / 60;
          const x = plotX + u * plotW;
          const phase = u * 22 + timeSec * 5.2;
          const y = midY + (Math.sin(phase) * 0.65 + Math.sin(phase * 2.37) * 0.35) * (plotH * 0.38);
          if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
        }
        ctx.stroke();

        // Stabilized flat line (emerald)
        ctx.beginPath();
        for (let i = 0; i <= 60; i++) {
          const u = i / 60;
          const x = plotX + u * plotW;
          const y = midY + Math.sin(u * 10 + timeSec * 2.0) * (plotH * 0.032);
          if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
        }
        ctx.strokeStyle = 'rgba(48, 209, 88, 0.25)';
        ctx.lineWidth = 7;
        ctx.stroke();
        ctx.strokeStyle = '#30d158';
        ctx.lineWidth = 2.6;
        ctx.stroke();
        ctx.restore();
      }

      // Beat 1: Arrow points to the golden rotating orbit
      const env1 = beatEnvelope(t, 0.12, 0.48);
      if (env1) {
        this.drawArrowCallout(ctx, {
          targetX: cx + tapOrbit * 0.68,
          targetY: cy - tapOrbit * 0.72,
          boxX: compact ? W * 0.5 : cx + 30,
          boxY: Math.max(114, cy - cellR - 86),
          text: 'Rotate by φ every frame.',
          sub: 'The older demo blends four taps per frame.',
          accent: 'gold',
          env: env1,
          curve: -1,
          timeSec,
        });
      }

      // Beat 2: Arrow points right at the flat emerald stabilized waveform
      const env2 = beatEnvelope(t, 0.56, 0.96);
      if (env2 && panelY + panelH < H - 24) {
        this.drawArrowCallout(ctx, {
          targetX: plotX + plotW * 0.55,
          targetY: midY - 4,
          boxX: panelX + panelW * 0.5,
          boxY: Math.max(114, panelY - 72),
          text: 'Smoothing can add motion trails.',
          accent: 'emerald',
          env: env2,
          curve: 1,
          timeSec,
        });
      }
    }

    // CHAPTER 6: Shared Cubic B-Spline Liquid Glass -> Shared field
    renderChapter6(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#04060b';
      ctx.fillRect(0, 0, W, H);

      const splineT = easeInOutCubic(smoothstep(0.0, 0.48, t));
      const revealT = easeInOutCubic(smoothstep(0.46, 0.82, t));

      let imgRect = { dx: 0, dy: 0, dw: W, dh: H };
      if (Assets.tokyo) {
        imgRect = coverRect(Assets.tokyo.naturalWidth, Assets.tokyo.naturalHeight, W, H);
        ctx.save();
        ctx.globalAlpha = lerp(0.14, 1.0, revealT);
        const z = lerp(1.22, 1.0, revealT);
        ctx.translate(W * 0.5, H * 0.5);
        ctx.scale(z, z);
        ctx.translate(-W * 0.5, -H * 0.5);
        ctx.drawImage(Assets.tokyo, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
        ctx.restore();
      }

      const waveAlpha = 1 - smoothstep(0.50, 0.82, t);
      let splineNodeX = W * 0.58;
      let splineNodeY = H * 0.42;

      if (waveAlpha > 0.01) {
        ctx.save();
        ctx.globalAlpha = waveAlpha;
        const rows = 7;
        const cols = 12;
        const padX = W * 0.14;
        const padY = H * 0.28;
        const spanW = W - padX * 2;
        const spanH = H - padY * 2;

        ctx.strokeStyle = 'rgba(56, 189, 248, 0.20)';
        ctx.lineWidth = 1.1;
        ctx.beginPath();
        for (let c = 0; c < cols; c++) {
          const u = c / (cols - 1);
          const x = padX + u * spanW;
          for (let s = 0; s <= 24; s++) {
            const v = s / 24;
            const rFloat = v * (rows - 1);
            const y = padY + v * spanH
              + Math.sin(u * Math.PI * 3 + rFloat * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - rFloat * 0.9 + timeSec * 1.1) * 10 * splineT;
            if (s === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
          }
        }
        ctx.stroke();

        const lg = ctx.createLinearGradient(padX, 0, padX + spanW, 0);
        lg.addColorStop(0, 'rgba(56, 189, 248, 0.15)');
        lg.addColorStop(0.5, 'rgba(0, 229, 255, 0.85)');
        lg.addColorStop(1, 'rgba(48, 209, 88, 0.45)');
        ctx.strokeStyle = lg;
        ctx.lineWidth = 2.1;

        for (let r = 0; r < rows; r++) {
          const baseY = padY + (r / (rows - 1)) * spanH;
          ctx.beginPath();
          for (let s = 0; s <= 40; s++) {
            const u = s / 40;
            const x = padX + u * spanW;
            const y = baseY
              + Math.sin(u * Math.PI * 3 + r * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - r * 0.9 + timeSec * 1.1) * 10 * splineT;
            if (s === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
          }
          ctx.stroke();
        }

        ctx.fillStyle = '#ffffff';
        ctx.beginPath();
        for (let r = 0; r < rows; r++) {
          const baseY = padY + (r / (rows - 1)) * spanH;
          for (let c = 0; c < cols; c++) {
            const u = c / (cols - 1);
            const x = padX + u * spanW;
            const y = baseY
              + Math.sin(u * Math.PI * 3 + r * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - r * 0.9 + timeSec * 1.1) * 10 * splineT;
            if (r === 1 && c === 7) {
              splineNodeX = x;
              splineNodeY = y;
            }
            ctx.moveTo(x + 3.2, y);
            ctx.arc(x, y, 3.2, 0, TAU);
          }
        }
        ctx.fill();
        ctx.restore();
      }

      // Beat 1: Arrow points to the rippling Cubic B-Spline mesh node
      const env1 = beatEnvelope(t, 0.12, 0.48);
      if (env1) {
        this.drawArrowCallout(ctx, {
          targetX: splineNodeX,
          targetY: splineNodeY,
          boxX: W * 0.34,
          boxY: Math.max(116, H * 0.17),
          text: 'A cubic spline smooths the field.',
          accent: 'cyan',
          env: env1,
          curve: 1,
          timeSec,
        });
      }

      if (revealT > 0.05) {
        const panelW = clamp(W * 0.50, 290, 600);
        const panelH = clamp(H * 0.33, 175, 280);
        const px = (W - panelW) * 0.5;
        const py = (H - panelH) * 0.5 + 42;

        // Pure, uncluttered Liquid Glass surface — zero text stamped over it
        drawLiquidGlassPanel2D(
          ctx, px, py, panelW, panelH, 36, Assets.tokyoFrost, imgRect,
          '', '', revealT
        );

        // Beat 2: Arrow points right to the luminous Liquid Glass bevel
        const env2 = beatEnvelope(t, 0.60, 0.97);
        if (env2) {
          this.drawArrowCallout(ctx, {
            targetX: px + panelW * 0.64,
            targetY: py + 16,
            boxX: Math.min(W * 0.74, px + panelW * 0.78),
            boxY: Math.max(108, py - 108),
            text: 'Share the field across panels.',
            sub: 'Measure capture and reconstruction together.',
            accent: 'emerald',
            env: env2,
            curve: -1,
            timeSec,
          });
        }
      }
    }

    render(timeSec) {
      const diff = this.targetP - this.smoothP;
      if (Math.abs(diff) < 0.00015) this.smoothP = this.targetP;
      else this.smoothP += diff * 0.14;

      if (!this.visible) return;

      const p = clamp(this.smoothP, 0, 0.99999);
      const scaled = p * CHAPTER_COUNT;
      const chIdx = Math.min(CHAPTER_COUNT - 1, Math.floor(scaled));
      const localT = clamp(scaled - chIdx, 0, 1);

      this.setActiveChapter(chIdx);

      const ctx = this.ctx;
      ctx.save();
      ctx.scale(this.dpr, this.dpr);

      switch (chIdx) {
        case 0: this.renderChapter1(ctx, localT, timeSec); break;
        case 1: this.renderChapter2(ctx, localT, timeSec); break;
        case 2: this.renderChapter3(ctx, localT, timeSec); break;
        case 3: this.renderChapter4(ctx, localT, timeSec); break;
        case 4: this.renderChapter5(ctx, localT, timeSec); break;
        case 5: this.renderChapter6(ctx, localT, timeSec); break;
      }

      ctx.restore();
    }
  }

  // --------------------------------------------------------------------------
  // INTERACTIVE LIVE PLAYGROUND — REAL WEBGL2 GPU HYPERBLUR
  // --------------------------------------------------------------------------
  class PlaygroundStage {
    constructor() {
      this.stageEl = document.getElementById('pg-stage');
      this.canvas = document.getElementById('pg-canvas');
      this.dividerEl = document.getElementById('pg-divider');
      this.modeTagEl = document.getElementById('pg-mode-tag');
      this.sigmaSlider = document.getElementById('sigma-slider');
      this.sigmaReadout = document.getElementById('sigma-readout');
      this.statKb = document.getElementById('pg-stat-kb');
      this.statTaps = document.getElementById('pg-stat-taps');
      this.statMs = document.getElementById('pg-stat-ms');

      this.scene = 'tokyo';
      this.mode = 'temporal'; // 'static' | 'temporal' | 'coverage'
      this.sigma = 48;
      this.motion = 'drift';  // 'still' | 'drift'
      this.split = 0.48;
      this.dragging = false;
      this.visible = false;

      this.w = 960;
      this.h = 540;
      this.dpr = 1;
      this.frameCounter = 0;

      this.gl = this.canvas.getContext('webgl2', {
        alpha: false,
        antialias: false,
        depth: false,
        stencil: false,
        powerPreference: 'high-performance',
      });
      this.gpuReady = false;
      this.textures = {};
      this.coarseW = 0;
      this.coarseH = 0;
      this.fboDown = null;
      this.fboPing = null;
      this.fboPong = null;
      this.histValid = false;
      this.prevU0 = 0;
      this.prevV0 = 0;

      if (this.gl) this.initGL();
      this.resize();
      this.bindControls();
      this.observeVisibility();
      this.updateReadouts();
    }

    initGL() {
      const gl = this.gl;
      this.vao = gl.createVertexArray();
      this.progDown = createProgram(gl, VS_FULLSCREEN, FS_DOWNSAMPLE);
      this.progRes = createProgram(gl, VS_FULLSCREEN, FS_RESIDUAL_EMA);
      this.progDisp = createProgram(gl, VS_FULLSCREEN, FS_PLAYGROUND_DISPLAY);
      if (!this.progDown || !this.progRes || !this.progDisp) {
        this.gl = null;
        return;
      }
      this.uDown = {
        src: gl.getUniformLocation(this.progDown, 'uSrc'),
        coarseSize: gl.getUniformLocation(this.progDown, 'uCoarseSize'),
        uvBounds: gl.getUniformLocation(this.progDown, 'uUvBounds'),
        mode: gl.getUniformLocation(this.progDown, 'uMode'),
        phase: gl.getUniformLocation(this.progDown, 'uPhase'),
      };
      this.uRes = {
        coarse: gl.getUniformLocation(this.progRes, 'uCoarse'),
        hist: gl.getUniformLocation(this.progRes, 'uHist'),
        coarseSize: gl.getUniformLocation(this.progRes, 'uCoarseSize'),
        shiftCells: gl.getUniformLocation(this.progRes, 'uShiftCells'),
        sigmaRes: gl.getUniformLocation(this.progRes, 'uSigmaRes'),
        useTemporal: gl.getUniformLocation(this.progRes, 'uUseTemporal'),
        hasHist: gl.getUniformLocation(this.progRes, 'uHasHist'),
      };
      this.uDisp = {
        sharp: gl.getUniformLocation(this.progDisp, 'uSharp'),
        coarse: gl.getUniformLocation(this.progDisp, 'uCoarse'),
        coarseSize: gl.getUniformLocation(this.progDisp, 'uCoarseSize'),
        uvBounds: gl.getUniformLocation(this.progDisp, 'uUvBounds'),
        split: gl.getUniformLocation(this.progDisp, 'uSplit'),
      };
    }

    uploadAssets() {
      if (!this.gl) return;
      if (Assets.tokyo) {
        this.textures.tokyo = {
          tex: createTextureFromImage(this.gl, Assets.tokyo),
          w: Assets.tokyo.naturalWidth,
          h: Assets.tokyo.naturalHeight,
        };
      }
      if (Assets.alpine) {
        this.textures.alpine = {
          tex: createTextureFromImage(this.gl, Assets.alpine),
          w: Assets.alpine.naturalWidth,
          h: Assets.alpine.naturalHeight,
        };
      }
      this.gpuReady = true;
    }

    ensureFBOs(cw, ch) {
      if (this.coarseW === cw && this.coarseH === ch && this.fboDown) return;
      const gl = this.gl;
      for (const f of [this.fboDown, this.fboPing, this.fboPong]) {
        if (f) {
          gl.deleteFramebuffer(f.fb);
          gl.deleteTexture(f.tex);
        }
      }
      this.coarseW = cw;
      this.coarseH = ch;
      this.fboDown = createFBO(gl, cw, ch);
      this.fboPing = createFBO(gl, cw, ch);
      this.fboPong = createFBO(gl, cw, ch);
      this.updateReadouts();
      this.histValid = false;
    }

    resize() {
      const rect = this.stageEl.getBoundingClientRect();
      this.dpr = Math.min(window.devicePixelRatio || 1, 2);
      this.w = Math.max(1, rect.width);
      this.h = Math.max(1, rect.height);
      this.canvas.width = Math.round(this.w * this.dpr);
      this.canvas.height = Math.round(this.h * this.dpr);
    }

    observeVisibility() {
      const obs = new IntersectionObserver(
        (entries) => { this.visible = entries[0].isIntersecting; },
        { rootMargin: '140px' }
      );
      obs.observe(this.stageEl);
    }

    bindControls() {
      const bindSegmented = (id, attr, cb) => {
        const group = document.getElementById(id);
        if (!group) return;
        group.addEventListener('click', (e) => {
          const btn = e.target.closest('.seg-btn');
          if (!btn) return;
          group.querySelectorAll('.seg-btn').forEach((b) => {
            b.classList.toggle('active', b === btn);
            b.setAttribute('aria-checked', String(b === btn));
          });
          cb(btn.dataset[attr]);
          this.histValid = false;
          this.updateReadouts();
        });
      };

      bindSegmented('scene-toggle', 'scene', (v) => { this.scene = v; });
      bindSegmented('mode-toggle', 'mode', (v) => { this.mode = v; });
      bindSegmented('motion-toggle', 'motion', (v) => { this.motion = v; });

      this.sigmaSlider.addEventListener('input', () => {
        this.sigma = Number(this.sigmaSlider.value);
        this.histValid = false;
        this.updateReadouts();
      });

      const updateSplitFromClientX = (clientX) => {
        const rect = this.stageEl.getBoundingClientRect();
        this.split = clamp((clientX - rect.left) / rect.width, 0.05, 0.95);
        this.dividerEl.style.left = `${(this.split * 100).toFixed(2)}%`;
        this.dividerEl.setAttribute('aria-valuenow', String(Math.round(this.split * 100)));
      };

      const startDrag = (e) => {
        this.dragging = true;
        this.stageEl.setPointerCapture(e.pointerId);
        updateSplitFromClientX(e.clientX);
      };

      this.dividerEl.addEventListener('pointerdown', startDrag);
      this.stageEl.addEventListener('pointerdown', startDrag);
      this.stageEl.addEventListener('pointermove', (e) => {
        if (!this.dragging) return;
        updateSplitFromClientX(e.clientX);
      });
      const endDrag = () => { this.dragging = false; };
      this.stageEl.addEventListener('pointerup', endDrag);
      this.stageEl.addEventListener('pointercancel', endDrag);

      this.dividerEl.addEventListener('keydown', (e) => {
        if (e.key === 'ArrowLeft') {
          this.split = clamp(this.split - 0.03, 0.05, 0.95);
          this.dividerEl.style.left = `${(this.split * 100).toFixed(2)}%`;
        } else if (e.key === 'ArrowRight') {
          this.split = clamp(this.split + 0.03, 0.05, 0.95);
          this.dividerEl.style.left = `${(this.split * 100).toFixed(2)}%`;
        }
      });
    }

    updateReadouts() {
      const modeNames = {
        static: 'Static BN-RC4',
        temporal: 'Temporal T-BN-RC4',
        coverage: 'Complementary 16',
      };
      this.sigmaReadout.textContent = `${this.sigma}`;
      this.modeTagEl.textContent = `${modeNames[this.mode]} · size ${this.sigma}`;

      const w = this.coarseW, h = this.coarseH;
      this.statKb.textContent = this.fboDown ? (w * h * 4 / 1024).toFixed(2) + ' KiB' : '—';
      this.statTaps.textContent = this.mode === 'coverage' ? '16' : '4';
      this.statMs.textContent = this.fboDown ? w + ' × ' + h : '—';
    }

    render(timeSec) {
      if (!this.visible || !this.gl || !this.gpuReady) return;
      const src = this.textures[this.scene];
      if (!src) return;

      this.frameCounter++;
      const gl = this.gl;

      const panAmp = this.motion === 'drift' ? 0.028 : 0;
      const panU = Math.sin(timeSec * 0.72) * panAmp;
      const panV = Math.cos(timeSec * 0.54) * (panAmp * 0.45);

      const rect = coverRect(src.w, src.h, this.w, this.h);
      const padScale = 1.09;
      const shiftX = -panU * rect.dw * padScale;
      const shiftY = -panV * rect.dh * padScale;

      const u0 = ((-this.w * 0.5 - shiftX) / padScale + this.w * 0.5 - rect.dx) / rect.dw;
      const u1 = ((this.w * 0.5 - shiftX) / padScale + this.w * 0.5 - rect.dx) / rect.dw;
      const v0Top = ((-this.h * 0.5 - shiftY) / padScale + this.h * 0.5 - rect.dy) / rect.dh;
      const v1Top = ((this.h * 0.5 - shiftY) / padScale + this.h * 0.5 - rect.dy) / rect.dh;
      // Convert top-down image V to bottom-up WebGL texture V
      const v0 = 1.0 - v1Top;
      const v1 = 1.0 - v0Top;

      const cw = clamp(Math.round(1440 / this.sigma), 16, 96);
      const ch = Math.max(10, Math.round(cw * (this.h / Math.max(1, this.w))));
      this.ensureFBOs(cw, ch);

      const cellU = (u1 - u0) / cw;
      const cellV = (v1 - v0) / ch;
      const shiftCellsX = this.histValid ? (u0 - this.prevU0) / cellU : 0;
      const shiftCellsY = this.histValid ? (v0 - this.prevV0) / cellV : 0;

      const modeInt = this.mode === 'static' ? 0 : (this.mode === 'temporal' ? 1 : 2);
      const phase = (this.frameCounter * 0.61803398875) % 1.0;

      gl.bindVertexArray(this.vao);

      // Pass 1: Direct Coarse Lattice Downsample on GPU
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fboDown.fb);
      gl.viewport(0, 0, cw, ch);
      gl.useProgram(this.progDown);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, src.tex);
      gl.uniform1i(this.uDown.src, 0);
      gl.uniform2f(this.uDown.coarseSize, cw, ch);
      gl.uniform4f(this.uDown.uvBounds, u0, v0, u1, v1);
      gl.uniform1i(this.uDown.mode, modeInt);
      gl.uniform1f(this.uDown.phase, phase);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      // Pass 2: Residual 5x5 Gaussian + Optional 3x3 Variance-Clamped Temporal EMA
      gl.bindFramebuffer(gl.FRAMEBUFFER, this.fboPong.fb);
      gl.viewport(0, 0, cw, ch);
      gl.useProgram(this.progRes);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.fboDown.tex);
      gl.uniform1i(this.uRes.coarse, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.fboPing.tex);
      gl.uniform1i(this.uRes.hist, 1);
      gl.uniform2f(this.uRes.coarseSize, cw, ch);
      gl.uniform2f(this.uRes.shiftCells, shiftCellsX, shiftCellsY);
      gl.uniform1f(this.uRes.sigmaRes, 1.15);
      gl.uniform1i(this.uRes.useTemporal, modeInt === 1 ? 1 : 0);
      gl.uniform1i(this.uRes.hasHist, this.histValid ? 1 : 0);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      // Swap ping/pong history
      const tmp = this.fboPing;
      this.fboPing = this.fboPong;
      this.fboPong = tmp;
      this.histValid = true;
      this.prevU0 = u0;
      this.prevV0 = v0;

      // Pass 3: Shared 4-Tap Cubic B-Spline Split-Screen Display
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      gl.useProgram(this.progDisp);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, src.tex);
      gl.uniform1i(this.uDisp.sharp, 0);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.fboPing.tex);
      gl.uniform1i(this.uDisp.coarse, 1);
      gl.uniform2f(this.uDisp.coarseSize, cw, ch);
      gl.uniform4f(this.uDisp.uvBounds, u0, v0, u1, v1);
      gl.uniform1f(this.uDisp.split, this.split);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    }
  }

  // --------------------------------------------------------------------------
  // VERIFIED APPLE M3 BENCHMARKS ANIMATOR
  // --------------------------------------------------------------------------
  function initBenchmarks() {
    const card = document.getElementById('bench-card');
    if (!card) return;
    const rows = Array.from(card.querySelectorAll('.bench-row'));
    let triggered = false;

    const triggerBars = () => {
      if (triggered) return;
      triggered = true;
      rows.forEach((row, idx) => {
        const ms = parseFloat(row.dataset.ms);
        const max = parseFloat(row.dataset.max);
        const bar = row.querySelector('.bench-bar');
        const pct = Math.max(2.2, (ms / max) * 100);
        setTimeout(() => { bar.style.width = `${pct.toFixed(2)}%`; }, idx * 75);
      });
    };

    const obs = new IntersectionObserver(
      (entries) => {
        if (entries[0].isIntersecting) {
          triggerBars();
          obs.disconnect();
        }
      },
      { threshold: 0.22 }
    );
    obs.observe(card);
  }

  // Smooth anchor scrolling (replaces global CSS scroll-behavior: smooth so trackpad scroll stays zero-lag)
  function initSmoothAnchors() {
    document.querySelectorAll('a[href^="#"]').forEach((link) => {
      link.addEventListener('click', (e) => {
        const target = document.querySelector(link.getAttribute('href'));
        if (!target) return;
        e.preventDefault();
        target.scrollIntoView({ behavior: 'smooth', block: 'start' });
      });
    });
  }

  // --------------------------------------------------------------------------
  // BOOTSTRAP & MAIN RENDER LOOP
  // --------------------------------------------------------------------------
  async function main() {
    const heroCanvas = document.getElementById('hero-canvas');
    const storyCanvas = document.getElementById('story-canvas');
    const storyTrack = document.getElementById('story-track');

    const hero = new HeroStage(heroCanvas);
    const story = new StoryStage(storyCanvas, storyTrack);
    const playground = new PlaygroundStage();

    const heroObs = new IntersectionObserver(
      (entries) => { hero.visible = entries[0].isIntersecting; },
      { rootMargin: '120px' }
    );
    heroObs.observe(document.getElementById('hero'));

    initSmoothAnchors();
    initBenchmarks();

    await initAssets();
    hero.uploadAssets();
    playground.uploadAssets();
    story.measureTrack();

    let resizeTimer = null;
    window.addEventListener('resize', () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => {
        hero.resize();
        story.resize();
        playground.resize();
      }, 80);
    }, { passive: true });

    const startTime = performance.now();
    function tick(now) {
      const timeSec = (now - startTime) * 0.001;
      hero.render(timeSec);
      story.render(timeSec);
      playground.render(timeSec);
      requestAnimationFrame(tick);
    }
    requestAnimationFrame(tick);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', main);
  } else {
    main();
  }
})();
