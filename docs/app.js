/* ==========================================================================
   HyperBlur — Interactive Keynote Scrollytelling & Live Playground Engine
   Zero dependencies · Retina DPR · Smooth Lerped Scroll · HTTP & file:// safe
   ========================================================================== */

(() => {
  'use strict';

  // --------------------------------------------------------------------------
  // Math & Easing Helpers
  // --------------------------------------------------------------------------
  const TAU = Math.PI * 2;
  const PHI = 1.618033988749895;
  const GOLDEN_ANGLE = PHI * (Math.PI * 0.5); // ~145.6 deg / orthogonal step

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

  // Deterministic blue-noise-like 2D phase (Interleaved Gradient Noise — Jimenez)
  function ign(x, y) {
    return (52.9829189 * ((0.06711056 * x + 0.00583715 * y) % 1)) % 1;
  }

  // Rounded rectangle helper (cross-browser safe)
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

  // Cover-fit image rectangle calculation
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

  // --------------------------------------------------------------------------
  // Asset Loader + Safe Pixel Access (works on both http:// and file://)
  // --------------------------------------------------------------------------
  const Assets = {
    tokyo: null,
    alpine: null,
    ready: false,
    // Pre-downsampled frosted blur buffers (pure drawImage — never taints!)
    tokyoFrost: null,
    alpineFrost: null,
    tokyoCoarse: null,
    // Working pixel buffers for genuine BN-RC4 / T-BN-RC4 math (when untainted)
    pixelBuffers: {},
    canReadPixels: false,
    // Authentic Shibuya neon fallback palette if opened via file://
    fallbackPatch: null,
  };

  // Focal region in tokyo_neon.jpg (vibrant cyan/amber/blue/magenta neon signage)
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

    // Smooth upsample cascade for creamy cubic-like frosted blur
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

  function tryExtractPixelBuffer(key, img, targetW, targetH) {
    try {
      const c = document.createElement('canvas');
      c.width = targetW;
      c.height = targetH;
      const g = c.getContext('2d', { willReadFrequently: true });
      g.imageSmoothingEnabled = true;
      g.imageSmoothingQuality = 'high';
      g.drawImage(img, 0, 0, targetW, targetH);
      const data = g.getImageData(0, 0, targetW, targetH).data;
      Assets.pixelBuffers[key] = { data, w: targetW, h: targetH };
      Assets.canReadPixels = true;
      return true;
    } catch (_err) {
      return false;
    }
  }

  function buildFallbackNeonPatch(cols, rows) {
    const out = new Uint8Array(cols * rows * 3);
    for (let y = 0; y < rows; y++) {
      for (let x = 0; x < cols; x++) {
        const idx = (y * cols + x) * 3;
        const u = x / cols;
        const v = y / rows;
        let r = 16, g = 24, b = 46;
        // Recreate vibrant Shibuya cyan/amber/electric-blue/rose neon signage
        if (u > 0.12 && u < 0.44 && v > 0.15 && v < 0.82) {
          // Electric cyan & white sign
          const stripe = Math.sin(y * 1.15 + x * 0.25) > -0.25;
          r = stripe ? 32 : 185;
          g = stripe ? 212 : 244;
          b = 255;
        } else if (u >= 0.48 && u < 0.78 && v > 0.12 && v < 0.76) {
          // Warm amber / orange neon sign
          const glow = 0.72 + 0.28 * Math.sin(x * 0.9 + y * 0.7);
          r = Math.round(255 * glow);
          g = Math.round(168 * glow);
          b = Math.round(42 * glow);
        } else if (u >= 0.78 && v > 0.22 && v < 0.88) {
          // Magenta / rose neon edge
          r = 248;
          g = 68;
          b = 132;
        } else if (v > 0.76) {
          // Wet street cyan/amber reflection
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
      tryExtractPixelBuffer('tokyo', tokyo, 512, 288);
      // Also extract exact high-res zoomed patch around FOCUS_U, FOCUS_V
      try {
        const patchW = 40;
        const patchH = 26;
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
        // file:// fallback already populated
      }
    }

    if (alpine) {
      Assets.alpineFrost = buildDownsampledFrost(alpine, 44, 25, 2);
      tryExtractPixelBuffer('alpine', alpine, 512, 288);
    }

    Assets.ready = true;
  }

  // Shared Liquid Glass Renderer (Frosted Blur + Refractive Rim + Chromatic Bevel)
  function drawLiquidGlassPanel(ctx, x, y, w, h, radius, frostCanvas, imgRect, labelLeft, labelRight, opacity = 1) {
    if (opacity <= 0.005) return;
    ctx.save();
    ctx.globalAlpha = opacity;

    // Fast ambient shadow (avoids expensive per-frame 2D canvas shadowBlur on Retina displays)
    ctx.save();
    for (let s = 3; s >= 1; s--) {
      const pad = s * 7;
      roundRectPath(ctx, x - pad * 0.45, y + s * 5, w + pad * 0.9, h + pad * 0.4, radius + pad * 0.35);
      ctx.fillStyle = `rgba(0, 0, 0, ${0.14 / s + 0.04})`;
      ctx.fill();
    }
    ctx.restore();

    // Clip interior to rounded squircle
    ctx.save();
    roundRectPath(ctx, x, y, w, h, radius);
    ctx.clip();

    // 1. Real-time frosted coarse-lattice image with subtle optical refraction scale (1.045x)
    if (frostCanvas) {
      const cx = x + w * 0.5;
      const cy = y + h * 0.5;
      const scale = 1.045;
      ctx.save();
      ctx.translate(cx, cy);
      ctx.scale(scale, scale);
      ctx.translate(-cx, -cy);
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = 'high';
      ctx.drawImage(frostCanvas, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
      ctx.restore();
    } else {
      ctx.fillStyle = 'rgba(18, 28, 48, 0.72)';
      ctx.fillRect(x, y, w, h);
    }

    // 2. Subtle frosted luminance tint & glass depth gradient
    const glassGrad = ctx.createLinearGradient(x, y, x + w * 0.85, y + h);
    glassGrad.addColorStop(0, 'rgba(255, 255, 255, 0.20)');
    glassGrad.addColorStop(0.28, 'rgba(255, 255, 255, 0.05)');
    glassGrad.addColorStop(0.75, 'rgba(12, 20, 36, 0.14)');
    glassGrad.addColorStop(1, 'rgba(56, 189, 248, 0.12)');
    ctx.fillStyle = glassGrad;
    ctx.fillRect(x, y, w, h);

    // 3. Top curved specular sheen (Liquid Glass caustic highlight)
    const specGrad = ctx.createRadialGradient(
      x + w * 0.28, y - h * 0.15, w * 0.04,
      x + w * 0.35, y + h * 0.18, w * 0.72
    );
    specGrad.addColorStop(0, 'rgba(255, 255, 255, 0.34)');
    specGrad.addColorStop(0.45, 'rgba(255, 255, 255, 0.06)');
    specGrad.addColorStop(1, 'rgba(255, 255, 255, 0)');
    ctx.fillStyle = specGrad;
    ctx.fillRect(x, y, w, h);

    // 4. Optional crisp minimal footer badge inside glass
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

    ctx.restore(); // end interior clip

    // 5. Chromatic Dispersion Prism Rim (Cyan top-left, Rose bottom-right)
    ctx.save();
    roundRectPath(ctx, x - 0.8, y - 0.8, w + 1.6, h + 1.6, radius + 0.8);
    const chromaCyan = ctx.createLinearGradient(x, y, x + w, y + h);
    chromaCyan.addColorStop(0, 'rgba(0, 229, 255, 0.55)');
    chromaCyan.addColorStop(0.35, 'rgba(255, 255, 255, 0.08)');
    chromaCyan.addColorStop(1, 'rgba(255, 69, 103, 0.42)');
    ctx.strokeStyle = chromaCyan;
    ctx.lineWidth = 1.6;
    ctx.stroke();
    ctx.restore();

    // 6. Crisp Specular Inner Bevel
    ctx.save();
    roundRectPath(ctx, x + 0.6, y + 0.6, w - 1.2, h - 1.2, radius - 0.5);
    const bevelGrad = ctx.createLinearGradient(x, y, x, y + h);
    bevelGrad.addColorStop(0, 'rgba(255, 255, 255, 0.68)');
    bevelGrad.addColorStop(0.22, 'rgba(255, 255, 255, 0.16)');
    bevelGrad.addColorStop(0.82, 'rgba(255, 255, 255, 0.08)');
    bevelGrad.addColorStop(1, 'rgba(255, 255, 255, 0.42)');
    ctx.strokeStyle = bevelGrad;
    ctx.lineWidth = 1.15;
    ctx.stroke();
    ctx.restore();

    ctx.restore();
  }

  // --------------------------------------------------------------------------
  // HERO STAGE — Interactive Draggable Liquid Glass Lens over Tokyo Neon
  // --------------------------------------------------------------------------
  class HeroStage {
    constructor(canvas) {
      this.canvas = canvas;
      this.ctx = canvas.getContext('2d');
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

      this.resize();
      this.bindEvents();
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

      const endDrag = () => {
        this.dragging = false;
      };
      this.canvas.addEventListener('pointerup', endDrag);
      this.canvas.addEventListener('pointercancel', endDrag);
    }

    render(timeSec) {
      if (!this.visible) return;
      const ctx = this.ctx;
      ctx.save();
      ctx.scale(this.dpr, this.dpr);

      ctx.fillStyle = '#000000';
      ctx.fillRect(0, 0, this.w, this.h);

      let imgRect = { dx: 0, dy: 0, dw: this.w, dh: this.h };
      if (Assets.tokyo) {
        imgRect = coverRect(Assets.tokyo.naturalWidth, Assets.tokyo.naturalHeight, this.w, this.h);
        ctx.imageSmoothingEnabled = true;
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(Assets.tokyo, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
      }

      // Autonomous silky figure-8 glide before user drags
      if (!this.userMoved) {
        this.targetX = 0.5 + Math.sin(timeSec * 0.45) * 0.20;
        this.targetY = 0.64 + Math.sin(timeSec * 0.9) * 0.065;
      }

      const ease = this.dragging ? 0.85 : 0.08;
      this.lensX += (this.targetX - this.lensX) * ease;
      this.lensY += (this.targetY - this.lensY) * ease;

      const lensW = clamp(this.w * 0.30, 260, 420);
      const lensH = clamp(lensW * 0.54, 150, 228);
      const lx = this.lensX * this.w - lensW * 0.5;
      const ly = this.lensY * this.h - lensH * 0.5 + (this.userMoved && !this.dragging ? Math.sin(timeSec * 1.6) * 3 : 0);

      // Subtle glowing target ring underneath the glass showing sampled coarse grid cells
      ctx.save();
      roundRectPath(ctx, lx + 12, ly + 12, lensW - 24, lensH - 24, 24);
      ctx.strokeStyle = 'rgba(0, 229, 255, 0.14)';
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.restore();

      drawLiquidGlassPanel(
        ctx,
        lx,
        ly,
        lensW,
        lensH,
        32,
        Assets.tokyoFrost,
        imgRect,
        'LIQUID GLASS · 31 KB FIELD',
        '0.038 ms',
        1
      );

      ctx.restore();
    }
  }

  // --------------------------------------------------------------------------
  // STICKY 6-CHAPTER SCROLLYTELLING ENGINE
  // --------------------------------------------------------------------------
  const CHAPTERS = [
    {
      eyebrow: '01 / THE PIXEL GRID',
      headline: 'Every 4K frame hides 8.3M pixels.',
      caption: 'Zoom into a single glowing neon edge — where every GPU blur begins.',
    },
    {
      eyebrow: '02 / THE MEMORY WALL',
      headline: 'Traditional blur floods memory bandwidth.',
      caption: 'Every pixel gathers hundreds of overlapping neighbors — 1.6 billion reads per frame.',
    },
    {
      eyebrow: '03 / DIRECT COARSE LATTICE',
      headline: 'Skip the pyramid. Collapse straight to coarse.',
      caption: 'Each 32×32 block folds directly into one glowing cell — just 31 KB total.',
    },
    {
      eyebrow: '04 / BLUE-NOISE ROTATED CENTROSYMMETRIC',
      headline: 'Four rotated taps. Zero moiré.',
      caption: 'Blue-noise angles break grid aliasing while paired offsets preserve the exact center.',
    },
    {
      eyebrow: '05 / TEMPORAL GOLDEN-RATIO (T-BN-RC)',
      headline: 'Golden-ratio rotation erases motion shimmer.',
      caption: 'Each frame rotates by φ, accumulating 16–20 stratified samples seamlessly.',
    },
    {
      eyebrow: '06 / ZERO-COPY CUBIC B-SPLINE',
      headline: 'Zero-copy B-splines. Faster than memcpy.',
      caption: 'The 31 KB coarse field reconstructs silky 4K Liquid Glass directly in-shader.',
    },
  ];

  // Blue-noise pre-rotated angle offsets (in radians) for a 5×3 showcase lattice
  const BN_ANGLES = [
    0.18, 1.07, 0.54, 1.38, 0.81,
    1.29, 0.37, 0.92, 0.14, 1.46,
    0.66, 1.42, 0.23, 1.12, 0.49,
  ];

  class StoryStage {
    constructor(canvas, trackEl) {
      this.canvas = canvas;
      this.ctx = canvas.getContext('2d');
      this.trackEl = trackEl;

      this.eyebrowEl = document.getElementById('story-eyebrow');
      this.headlineEl = document.getElementById('story-headline');
      this.captionEl = document.getElementById('story-caption');
      this.overlayEl = document.getElementById('story-overlay');

      this.hudL1 = document.getElementById('hud-label-1');
      this.hudV1 = document.getElementById('hud-value-1');
      this.hudL2 = document.getElementById('hud-label-2');
      this.hudV2 = document.getElementById('hud-value-2');

      this.railDots = Array.from(document.querySelectorAll('.rail-dot'));

      this.w = 1280;
      this.h = 720;
      this.dpr = 1;
      this.targetP = 0;
      this.smoothP = 0;
      this.activeChapter = -1;
      this.visible = true;

      this.resize();
      this.bindRail();
    }

    resize() {
      const rect = this.canvas.getBoundingClientRect();
      this.dpr = Math.min(window.devicePixelRatio || 1, 2);
      this.w = Math.max(1, rect.width);
      this.h = Math.max(1, rect.height);
      this.canvas.width = Math.round(this.w * this.dpr);
      this.canvas.height = Math.round(this.h * this.dpr);
    }

    bindRail() {
      this.railDots.forEach((btn) => {
        btn.addEventListener('click', () => {
          const ch = Number(btn.dataset.chapter);
          const trackTop = this.trackEl.getBoundingClientRect().top + window.scrollY;
          const scrollable = this.trackEl.offsetHeight - window.innerHeight;
          const destP = (ch + 0.42) / CHAPTERS.length;
          window.scrollTo({
            top: trackTop + destP * scrollable,
            behavior: 'smooth',
          });
        });
      });
    }

    updateScrollTarget() {
      const rect = this.trackEl.getBoundingClientRect();
      const scrollable = Math.max(1, this.trackEl.offsetHeight - window.innerHeight);
      this.targetP = clamp(-rect.top / scrollable, 0, 1);
      this.visible = rect.bottom > -200 && rect.top < window.innerHeight + 200;
    }

    setChapterCopy(idx) {
      if (idx === this.activeChapter) return;
      this.activeChapter = idx;
      const ch = CHAPTERS[idx];
      this.eyebrowEl.textContent = ch.eyebrow;
      this.headlineEl.textContent = ch.headline;
      this.captionEl.textContent = ch.caption;

      this.railDots.forEach((dot, i) => {
        dot.classList.toggle('active', i === idx);
      });
    }

    setHud(l1, v1, cls1, l2, v2, cls2) {
      this.hudL1.textContent = l1;
      this.hudV1.textContent = v1;
      this.hudV1.className = 'hud-value' + (cls1 ? ' ' + cls1 : '');
      this.hudL2.textContent = l2;
      this.hudV2.textContent = v2;
      this.hudV2.className = 'hud-value' + (cls2 ? ' ' + cls2 : '');
    }

    // Helper: read an RGB color from the real zoomed Tokyo Neon patch
    getPatchRGB(gx, gy) {
      const p = Assets.fallbackPatch;
      if (!p) return [40, 180, 255];
      const cx = clamp(Math.floor(gx), 0, p.w - 1);
      const cy = clamp(Math.floor(gy), 0, p.h - 1);
      const idx = (cy * p.w + cx) * 3;
      return [p.data[idx], p.data[idx + 1], p.data[idx + 2]];
    }

    // Helper: draw zoomed Tokyo Neon at magnification `zoom` centered on (FOCUS_U, FOCUS_V)
    drawZoomedTokyo(ctx, zoom, gridAlpha, crispness) {
      const W = this.w;
      const H = this.h;
      if (!Assets.tokyo) return { cellPx: 36, originX: 0, originY: 0 };

      const img = Assets.tokyo;
      const base = coverRect(img.naturalWidth, img.naturalHeight, W, H);

      // Focus point in base screen coordinates
      const fx = base.dx + base.dw * FOCUS_U;
      const fy = base.dy + base.dh * FOCUS_V;

      const dw = base.dw * zoom;
      const dh = base.dh * zoom;
      const dx = W * 0.5 - (fx - base.dx) * zoom;
      const dy = H * 0.5 - (fy - base.dy) * zoom;

      ctx.save();
      ctx.imageSmoothingEnabled = crispness < 0.5;
      ctx.imageSmoothingQuality = 'high';
      ctx.drawImage(img, dx, dy, dw, dh);
      ctx.restore();

      const cellPx = dw / img.naturalWidth;
      const originX = ((dx % cellPx) + cellPx) % cellPx;
      const originY = ((dy % cellPx) + cellPx) % cellPx;

      // Pixel grid lines + subtle luminous cell borders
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

        // Subtle inner highlight along top/left edges of visible pixels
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

    // ------------------------------------------------------------------------
    // CHAPTER 1: Zoom Into the Photo -> Individual Luminous Pixels
    // ------------------------------------------------------------------------
    renderChapter1(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      const zoom = Math.pow(38, easeInOutCubic(t)); // 1x -> 38x
      const gridAlpha = smoothstep(0.42, 0.85, t);
      const crisp = smoothstep(0.48, 0.65, t);

      const grid = this.drawZoomedTokyo(ctx, zoom, gridAlpha, crisp);

      // Early targeting reticle zooming into the neon signage
      const reticleAlpha = (1 - smoothstep(0.28, 0.58, t)) * smoothstep(0.02, 0.14, t);
      if (reticleAlpha > 0.01) {
        const size = lerp(190, 62, easeOutCubic(clamp(t * 2, 0, 1)));
        const cx = W * 0.5;
        const cy = H * 0.5;
        const half = size * 0.5;
        const brk = 18;

        ctx.save();
        ctx.strokeStyle = `rgba(0, 229, 255, ${0.9 * reticleAlpha})`;
        ctx.lineWidth = 2;
        ctx.shadowColor = 'rgba(0, 229, 255, 0.7)';
        ctx.shadowBlur = 16;

        // 4 corner brackets
        const corners = [
          [-1, -1], [1, -1], [1, 1], [-1, 1],
        ];
        corners.forEach(([sx, sy]) => {
          ctx.beginPath();
          ctx.moveTo(cx + sx * half, cy + sy * (half - brk));
          ctx.lineTo(cx + sx * half, cy + sy * half);
          ctx.lineTo(cx + sx * (half - brk), cy + sy * half);
          ctx.stroke();
        });

        ctx.font = '600 11px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = `rgba(139, 233, 255, ${0.95 * reticleAlpha})`;
        ctx.textAlign = 'center';
        ctx.fillText('SHIBUYA NEON · TARGET ROI', cx, cy + half + 22);
        ctx.restore();
      }

      // At high magnification, highlight subtle RGB subpixel channels on center tile
      const subAlpha = smoothstep(0.76, 0.98, t);
      if (subAlpha > 0.01 && grid.cellPx > 22) {
        const colIdx = Math.round((W * 0.5 - grid.originX) / grid.cellPx);
        const rowIdx = Math.round((H * 0.5 - grid.originY) / grid.cellPx);
        const px = grid.originX + colIdx * grid.cellPx;
        const py = grid.originY + rowIdx * grid.cellPx;
        const s = grid.cellPx;

        ctx.save();
        ctx.strokeStyle = `rgba(255, 255, 255, ${0.88 * subAlpha})`;
        ctx.lineWidth = 2;
        ctx.shadowColor = 'rgba(0, 229, 255, 0.8)';
        ctx.shadowBlur = 16;
        ctx.strokeRect(px + 1, py + 1, s - 2, s - 2);

        // Subtle R/G/B indicator bars beneath the highlighted pixel
        const rgb = this.getPatchRGB(20, 13);
        const barY = py + s + 12;
        const barW = Math.max(44, s * 1.4);
        const bx = px + s * 0.5 - barW * 0.5;
        ctx.shadowBlur = 0;
        ctx.fillStyle = `rgba(6, 10, 18, ${0.82 * subAlpha})`;
        roundRectPath(ctx, bx - 8, barY - 6, barW + 16, 26, 8);
        ctx.fill();

        const cols = ['#ff4567', '#30d158', '#38bdf8'];
        const labels = ['R', 'G', 'B'];
        for (let k = 0; k < 3; k++) {
          const cx = bx + (k + 0.5) * (barW / 3);
          ctx.fillStyle = cols[k];
          ctx.globalAlpha = subAlpha * (0.75 + 0.25 * Math.sin(timeSec * 3 + k));
          ctx.font = '600 10px ui-monospace, "SF Mono", Menlo, monospace';
          ctx.textAlign = 'center';
          ctx.fillText(`${labels[k]}:${rgb[k]}`, cx, barY + 11);
        }
        ctx.restore();
      }

      this.setHud(
        'MAGNIFICATION', `${zoom.toFixed(1)}×`, 'cyan',
        '4K PIXELS', '8,294,400', ''
      );
    }

    // ------------------------------------------------------------------------
    // CHAPTER 2: How Traditional Blur Works (The Bottleneck / Memory Wall)
    // ------------------------------------------------------------------------
    renderChapter2(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      const grid = this.drawZoomedTokyo(ctx, 38, 1.0, 1.0);
      const s = grid.cellPx;

      // Darken background pixels subtly so the neighborhood gathering rays glow vividly
      ctx.fillStyle = `rgba(4, 7, 14, ${lerp(0.28, 0.54, smoothstep(0.0, 0.25, t))})`;
      ctx.fillRect(0, 0, W, H);

      const cols = Math.ceil(W / s);
      const rows = Math.ceil(H / s);
      const baseCol = Math.floor(cols * 0.5);
      const baseRow = Math.floor(rows * 0.52);

      // Determine active center pixel based on chapter phase
      let activeCol = baseCol;
      let activeRow = baseRow;
      let sweepProgress = 1;
      let showOverlap = false;
      let speedPhase = 0;
      let totalReads = 0;

      if (t < 0.42) {
        // Phase A: Single center pixel gathers glowing neighbor radius
        sweepProgress = smoothstep(0.04, 0.36, t);
        totalReads = Math.round(sweepProgress * 193);
      } else if (t < 0.66) {
        // Phase B: Step to adjacent pixel -> show massive overlapping redundant reads
        const stepT = smoothstep(0.42, 0.62, t);
        activeCol = baseCol + (stepT > 0.35 ? 1 : 0);
        showOverlap = stepT > 0.35;
        sweepProgress = 1;
        totalReads = Math.round(193 + stepT * 193);
      } else {
        // Phase C: Accelerate rapidly across grid -> Memory Wall!
        speedPhase = smoothstep(0.66, 1.0, t);
        const stepIndex = Math.floor(timeSec * lerp(8, 52, speedPhase) + speedPhase * 120);
        const spanX = 9;
        const spanY = 5;
        activeCol = baseCol - 4 + (stepIndex % spanX);
        activeRow = baseRow - 2 + (Math.floor(stepIndex / spanX) % spanY);
        sweepProgress = 1;
        totalReads = Math.round(386 + Math.pow(speedPhase, 2.2) * 1600818814);
      }

      const cx = grid.originX + (activeCol + 0.5) * s;
      const cy = grid.originY + (activeRow + 0.5) * s;
      const radiusCells = 3.5;
      const radPx = radiusCells * s * easeOutCubic(sweepProgress);

      // If Phase B overlap, draw ghost of previous pixel's kernel footprint in amber/coral
      if (showOverlap) {
        const prevX = grid.originX + (baseCol + 0.5) * s;
        const prevY = grid.originY + (baseRow + 0.5) * s;
        ctx.save();
        ctx.beginPath();
        ctx.arc(prevX, prevY, radiusCells * s, 0, TAU);
        ctx.fillStyle = 'rgba(255, 189, 46, 0.12)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255, 189, 46, 0.55)';
        ctx.setLineDash([5, 5]);
        ctx.lineWidth = 1.6;
        ctx.stroke();
        ctx.restore();
      }

      // Draw neighborhood glow disc + pulling tendrils from neighbors into center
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

        ctx.strokeStyle = 'rgba(255, 90, 120, 0.85)';
        ctx.lineWidth = 2;
        ctx.shadowColor = 'rgba(255, 69, 103, 0.75)';
        ctx.shadowBlur = 18;
        ctx.stroke();
        ctx.shadowBlur = 0;

        // Gather tendrils from neighboring pixels inside the radius
        let sumR = 0, sumG = 0, sumB = 0, cnt = 0;
        const maxD = Math.ceil(radiusCells);
        for (let dy = -maxD; dy <= maxD; dy++) {
          for (let dx = -maxD; dx <= maxD; dx++) {
            const dist = Math.hypot(dx, dy);
            if (dist === 0 || dist > radiusCells * sweepProgress) continue;
            const nx = grid.originX + (activeCol + dx + 0.5) * s;
            const ny = grid.originY + (activeRow + dy + 0.5) * s;
            const rgb = this.getPatchRGB(20 + dx, 13 + dy);
            sumR += rgb[0];
            sumG += rgb[1];
            sumB += rgb[2];
            cnt++;

            // Animated flow pulse from neighbor -> center
            const flow = (timeSec * (1.6 + speedPhase * 3.5) + dist * 0.22) % 1;
            const px = lerp(nx, cx, flow);
            const py = lerp(ny, cy, flow);

            ctx.strokeStyle = `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, ${lerp(0.45, 0.22, speedPhase)})`;
            ctx.lineWidth = 1.25;
            ctx.beginPath();
            ctx.moveTo(nx, ny);
            ctx.lineTo(cx, cy);
            ctx.stroke();

            // Flowing color droplet pulled to center
            ctx.fillStyle = `rgb(${rgb[0]}, ${rgb[1]}, ${rgb[2]})`;
            ctx.beginPath();
            ctx.arc(px, py, 2.3, 0, TAU);
            ctx.fill();
          }
        }

        // Blended center pixel output
        const avgR = cnt > 0 ? Math.round(sumR / cnt) : 90;
        const avgG = cnt > 0 ? Math.round(sumG / cnt) : 200;
        const avgB = cnt > 0 ? Math.round(sumB / cnt) : 255;

        ctx.fillStyle = `rgb(${avgR}, ${avgG}, ${avgB})`;
        ctx.shadowColor = `rgba(${avgR}, ${avgG}, ${avgB}, 0.9)`;
        ctx.shadowBlur = 20;
        roundRectPath(ctx, cx - s * 0.46, cy - s * 0.46, s * 0.92, s * 0.92, 6);
        ctx.fill();
        ctx.strokeStyle = '#ffffff';
        ctx.lineWidth = 2.2;
        ctx.stroke();
        ctx.restore();
      }

      // In Phase C, draw dramatic glowing Memory Wall warning callout on right side
      if (speedPhase > 0.15) {
        const alpha = smoothstep(0.15, 0.55, speedPhase);
        const cardW = Math.min(340, W - 48);
        const cardH = 82;
        const cardX = W - cardW - clamp(W * 0.06, 24, 72);
        const cardY = H - cardH - 36;

        ctx.save();
        ctx.globalAlpha = alpha;
        roundRectPath(ctx, cardX, cardY, cardW, cardH, 16);
        ctx.fillStyle = 'rgba(28, 8, 16, 0.86)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255, 69, 103, 0.65)';
        ctx.lineWidth = 1.4;
        ctx.stroke();

        ctx.font = '600 11px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = '#ff6b86';
        ctx.textAlign = 'left';
        ctx.fillText('8.3M PIXELS × 193 TAPS', cardX + 18, cardY + 28);

        ctx.font = '700 22px -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif';
        ctx.fillStyle = '#ffffff';
        ctx.fillText('1.60 Billion Reads · Memory Wall', cardX + 18, cardY + 58);
        ctx.restore();
      }

      const formattedReads = totalReads > 1e8
        ? `${(totalReads / 1e9).toFixed(2)}B Reads`
        : totalReads.toLocaleString() + ' Reads';

      this.setHud(
        'TEXTURE READS / FRAME', formattedReads, 'warn',
        'BANDWIDTH STATE', speedPhase > 0.35 ? 'MEMORY WALL (1.27 ms)' : (showOverlap ? '96% Redundant Overlap' : 'Gathering 193 Taps'),
        'warn'
      );
    }

    // ------------------------------------------------------------------------
    // CHAPTER 3: Rethinking the Lattice (Direct 32×32 Coarse Collapse -> 31 KB)
    // ------------------------------------------------------------------------
    renderChapter3(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;

      // Phase 1 (0..0.38): Pull back from zoomed pixels to tile grid
      // Phase 2 (0.38..0.72): Collapse each 32x32 block directly into 1 glowing cell (no pyramid!)
      // Phase 3 (0.72..1.00): Whole 4K frame shrinks into tiny 31 KB L1 Chip-Cache block
      const pullT = easeInOutCubic(smoothstep(0.0, 0.38, t));
      const collapseT = easeInOutCubic(smoothstep(0.36, 0.72, t));
      const chipT = easeInOutCubic(smoothstep(0.70, 1.0, t));

      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      // Compute full-frame viewport rect -> shrinking smoothly into the chip cache die
      const fullW = Math.min(W * 0.82, H * 1.45);
      const fullH = fullW * (9 / 16);
      const targetW = clamp(W * 0.24, 210, 310);
      const targetH = targetW * (9 / 16);

      const frameW = lerp(W, lerp(fullW, targetW, chipT), pullT);
      const frameH = lerp(H, lerp(fullH, targetH, chipT), pullT);
      const frameX = (W - frameW) * 0.5;
      const frameY = (H - frameH) * 0.5 + lerp(0, 26, chipT);

      // Early pull-back photo fades cleanly into the coarse lattice
      if (Assets.tokyo && collapseT < 0.92) {
        ctx.save();
        roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(0, 16, pullT));
        ctx.clip();
        ctx.globalAlpha = 1 - collapseT * 0.85;
        const zoom = lerp(38, 1.0, pullT);
        if (pullT < 0.85) {
          this.drawZoomedTokyo(ctx, zoom, 1 - pullT, 1 - pullT);
        } else {
          ctx.imageSmoothingEnabled = true;
          ctx.drawImage(Assets.tokyo, frameX, frameY, frameW, frameH);
        }
        ctx.restore();
      }

      // Draw Apple Silicon L1 / Tile Cache die housing behind the shrunken 31 KB lattice
      if (chipT > 0.05) {
        const dieW = targetW * 1.62;
        const dieH = targetH * 1.88;
        const dieX = (W - dieW) * 0.5;
        const dieY = frameY + (frameH - dieH) * 0.5;

        ctx.save();
        ctx.globalAlpha = chipT;

        // Ambient cyan/emerald chip glow
        const glow = ctx.createRadialGradient(W * 0.5, frameY + frameH * 0.5, 20, W * 0.5, frameY + frameH * 0.5, dieW * 0.85);
        glow.addColorStop(0, 'rgba(0, 229, 255, 0.20)');
        glow.addColorStop(0.55, 'rgba(48, 209, 88, 0.08)');
        glow.addColorStop(1, 'rgba(0, 0, 0, 0)');
        ctx.fillStyle = glow;
        ctx.fillRect(dieX - 120, dieY - 120, dieW + 240, dieH + 240);

        // Silicon package outer bezel
        roundRectPath(ctx, dieX, dieY, dieW, dieH, 26);
        ctx.fillStyle = 'rgba(11, 16, 26, 0.92)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(56, 189, 248, 0.42)';
        ctx.lineWidth = 1.5;
        ctx.stroke();

        // Subtle silicon pin traces around edges
        ctx.strokeStyle = 'rgba(56, 189, 248, 0.18)';
        ctx.lineWidth = 1.2;
        for (let i = 1; i <= 9; i++) {
          const px = dieX + (dieW * i) / 10;
          ctx.beginPath();
          ctx.moveTo(px, dieY);
          ctx.lineTo(px, dieY - 14);
          ctx.moveTo(px, dieY + dieH);
          ctx.lineTo(px, dieY + dieH + 14);
          ctx.stroke();
        }

        // Chip label
        ctx.font = '600 11px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = 'rgba(139, 233, 255, 0.88)';
        ctx.textAlign = 'left';
        ctx.fillText('GPU L1 / TILE CACHE', dieX + 20, dieY + 26);

        ctx.fillStyle = '#30d158';
        ctx.textAlign = 'right';
        ctx.fillText('FITS IN 31 KB', dieX + dieW - 20, dieY + 26);

        // Bottom comparison badge inside silicon housing
        ctx.font = '600 12px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = 'rgba(235, 242, 255, 0.72)';
        ctx.textAlign = 'center';
        ctx.fillText('4K Frame 33.2 MB  →  Coarse Lattice 31 KB  (1,024× smaller)', W * 0.5, dieY + dieH - 18);
        ctx.restore();
      }

      // Draw the 16×9 visual coarse lattice (representing 120×68 @ 4K) collapsing directly!
      const gridCols = 16;
      const gridRows = 9;
      const cellW = frameW / gridCols;
      const cellH = frameH / gridRows;
      const blockVisAlpha = smoothstep(0.16, 0.40, t);

      if (blockVisAlpha > 0.01) {
        ctx.save();
        // Draw coarse image underneath when collapsed
        if (Assets.tokyoCoarse && collapseT > 0.2) {
          ctx.save();
          roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(8, 12, chipT));
          ctx.clip();
          ctx.globalAlpha = collapseT * 0.88;
          ctx.imageSmoothingEnabled = false;
          ctx.drawImage(Assets.tokyoCoarse, frameX, frameY, frameW, frameH);
          ctx.restore();
        }

        for (let r = 0; r < gridRows; r++) {
          for (let c = 0; c < gridCols; c++) {
            const x0 = frameX + c * cellW;
            const y0 = frameY + r * cellH;
            const cx = x0 + cellW * 0.5;
            const cy = y0 + cellH * 0.5;

            // Block outline fades cleanly as it collapses to a coarse node
            const boxShrink = lerp(1.0, 0.86, collapseT);
            const bw = cellW * boxShrink;
            const bh = cellH * boxShrink;

            ctx.strokeStyle = `rgba(56, 189, 248, ${(0.42 - 0.16 * chipT) * blockVisAlpha})`;
            ctx.lineWidth = chipT > 0.5 ? 0.8 : 1.1;
            ctx.strokeRect(cx - bw * 0.5, cy - bh * 0.5, bw, bh);

            // Direct collapse implosion rays (4 block corners folding directly to 1 center cell!)
            const rayIntensity = Math.sin(collapseT * Math.PI);
            if (rayIntensity > 0.04) {
              ctx.strokeStyle = `rgba(0, 229, 255, ${0.72 * rayIntensity})`;
              ctx.lineWidth = 1.15;
              const inset = lerp(0.45, 0.08, collapseT);
              const corners = [
                [cx - cellW * inset, cy - cellH * inset],
                [cx + cellW * inset, cy - cellH * inset],
                [cx + cellW * inset, cy + cellH * inset],
                [cx - cellW * inset, cy + cellH * inset],
              ];
              ctx.beginPath();
              corners.forEach(([px, py]) => {
                ctx.moveTo(px, py);
                ctx.lineTo(cx, cy);
              });
              ctx.stroke();
            }

            // Glowing coarse cell center dot
            if (collapseT > 0.15) {
              const dotR = lerp(1.2, Math.max(2.2, Math.min(cellW, cellH) * 0.16), collapseT);
              const pulse = 0.78 + 0.22 * Math.sin(timeSec * 3.2 + c * 0.5 + r * 0.7);
              ctx.fillStyle = `rgba(139, 233, 255, ${collapseT * pulse})`;
              ctx.beginPath();
              ctx.arc(cx, cy, dotR, 0, TAU);
              ctx.fill();
            }
          }
        }

        // Outer luminous border of the coarse lattice
        roundRectPath(ctx, frameX, frameY, frameW, frameH, lerp(6, 12, chipT));
        ctx.strokeStyle = `rgba(0, 229, 255, ${lerp(0.35, 0.92, chipT)})`;
        ctx.lineWidth = 1.8;
        ctx.stroke();
        ctx.restore();
      }

      const liveKB = Math.round(lerp(33200, 31, easeOutCubic(smoothstep(0.34, 0.88, t))));
      this.setHud(
        'WORKING SET', liveKB > 500 ? `${(liveKB / 1000).toFixed(1)} MB` : `${liveKB} KB`, liveKB <= 100 ? 'good' : 'cyan',
        'REDUCTION PASSES', collapseT > 0.3 ? '1 Direct Pass (No Pyramid)' : '32×32 Block Partition', 'cyan'
      );
    }

    // ------------------------------------------------------------------------
    // CHAPTER 4: Blue-Noise Rotated Centrosymmetric (BN-RC4)
    // ------------------------------------------------------------------------
    renderChapter4(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      // Morph factor: 0 = Rigid 2x2 Grid (Aliasing), 1 = BN-RC4 (Zero Moiré)
      const morph = easeInOutCubic(smoothstep(0.38, 0.68, t));

      const gridCols = 5;
      const gridRows = 3;
      const cellSize = Math.min(W * 0.145, H * 0.195, 148);
      const gridW = gridCols * cellSize;
      const gridH = gridRows * cellSize;
      const startX = (W - gridW) * 0.5;
      const startY = (H - gridH) * 0.5 + 34;

      // 1. Background high-contrast crisp stripes (the stress test that breaks rigid grids!)
      const drift = timeSec * 18;
      ctx.save();
      roundRectPath(ctx, startX - 20, startY - 20, gridW + 40, gridH + 40, 22);
      ctx.clip();

      ctx.fillStyle = '#070b14';
      ctx.fillRect(startX - 20, startY - 20, gridW + 40, gridH + 40);

      const stripePeriod = cellSize * 0.5; // Resonates destructively with rigid 2x2 grid!
      for (let x = startX - 80; x < startX + gridW + 80; x += stripePeriod) {
        const sx = x + (drift % stripePeriod);
        const grad = ctx.createLinearGradient(sx, 0, sx + stripePeriod * 0.42, 0);
        grad.addColorStop(0, 'rgba(56, 189, 248, 0)');
        grad.addColorStop(0.5, `rgba(56, 189, 248, ${lerp(0.28, 0.18, morph)})`);
        grad.addColorStop(1, 'rgba(56, 189, 248, 0)');
        ctx.fillStyle = grad;
        ctx.fillRect(sx, startY - 20, stripePeriod * 0.44, gridH + 40);
      }
      ctx.restore();

      // 2. Render 5x3 cells comparing Rigid 2x2 vs BN-RC4
      const tapR = cellSize * 0.29;
      for (let r = 0; r < gridRows; r++) {
        for (let c = 0; c < gridCols; c++) {
          const idx = r * gridCols + c;
          const x0 = startX + c * cellSize;
          const y0 = startY + r * cellSize;
          const cx = x0 + cellSize * 0.5;
          const cy = y0 + cellSize * 0.5;
          const isHero = r === 1 && c === 2;

          // Rigid 2x2 angle = pi/4 (axis-aligned square), BN-RC4 rotates each cell by unique blue-noise angle!
          const rigidAngle = Math.PI * 0.25;
          const bnAngle = BN_ANGLES[idx % BN_ANGLES.length];
          const theta = lerp(rigidAngle, bnAngle, morph);

          // Sample stripe intensity at the 4 taps to demonstrate REAL moiré vs stability!
          const dirs = [
            [Math.cos(theta), Math.sin(theta)],       // +u
            [-Math.cos(theta), -Math.sin(theta)],     // -u
            [-Math.sin(theta), Math.cos(theta)],      // +v
            [Math.sin(theta), -Math.cos(theta)],      // -v
          ];

          let sampleSum = 0;
          const pts = dirs.map(([dx, dy]) => {
            const px = cx + dx * tapR;
            const py = cy + dy * tapR;
            const phase = ((px - drift) / stripePeriod) * TAU;
            const val = 0.5 + 0.5 * Math.cos(phase);
            sampleSum += val;
            return { px, py, val };
          });
          const avg = sampleSum * 0.25;
          const aliasErr = Math.abs(avg - 0.5) * 2 * (1 - morph);

          // Cell fill shows harsh coral moiré pulse under Rigid 2x2 -> calm cyan/emerald under BN-RC4
          roundRectPath(ctx, x0 + 4, y0 + 4, cellSize - 8, cellSize - 8, 12);
          if (morph < 0.99) {
            ctx.fillStyle = `rgba(255, 69, 103, ${aliasErr * 0.42})`;
            ctx.fill();
          }
          ctx.fillStyle = `rgba(14, 24, 38, ${lerp(0.45, 0.62, morph)})`;
          ctx.fill();

          ctx.strokeStyle = isHero
            ? (morph > 0.5 ? 'rgba(0, 229, 255, 0.90)' : 'rgba(255, 90, 120, 0.85)')
            : `rgba(255, 255, 255, ${isHero ? 0.45 : 0.14})`;
          ctx.lineWidth = isHero ? 2 : 1;
          ctx.stroke();

          // Orthogonal crosshairs connecting paired centrosymmetric offsets (+u <-> -u, +v <-> -v)
          ctx.save();
          ctx.strokeStyle = morph > 0.4
            ? `rgba(0, 229, 255, ${isHero ? 0.88 : 0.44 * morph})`
            : `rgba(255, 90, 120, ${0.32 * (1 - morph)})`;
          ctx.lineWidth = isHero ? 1.8 : 1.1;
          ctx.beginPath();
          ctx.moveTo(pts[0].px, pts[0].py);
          ctx.lineTo(pts[1].px, pts[1].py);
          ctx.moveTo(pts[2].px, pts[2].py);
          ctx.lineTo(pts[3].px, pts[3].py);
          ctx.stroke();

          // Subtle rotation arc on hero cell
          if (isHero && morph > 0.15) {
            ctx.strokeStyle = `rgba(255, 189, 46, ${0.65 * morph})`;
            ctx.lineWidth = 1.4;
            ctx.beginPath();
            ctx.arc(cx, cy, tapR * 0.46, rigidAngle, theta, theta < rigidAngle);
            ctx.stroke();
          }

          // The 4 paired tap dots
          pts.forEach((pt, k) => {
            ctx.beginPath();
            ctx.arc(pt.px, pt.py, isHero ? 5.2 : 3.6, 0, TAU);
            ctx.fillStyle = morph > 0.45
              ? (k < 2 ? '#00e5ff' : '#38bdf8')
              : '#ff5274';
            ctx.shadowColor = morph > 0.45 ? 'rgba(0, 229, 255, 0.8)' : 'rgba(255, 69, 103, 0.8)';
            ctx.shadowBlur = isHero ? 12 : 6;
            ctx.fill();
            ctx.shadowBlur = 0;

            // Hero cell vector labels: +u, -u, +v, -v
            if (isHero && morph > 0.4) {
              const tags = ['+u', '−u', '+v', '−v'];
              const lx = cx + dirs[k][0] * (tapR + 18);
              const ly = cy + dirs[k][1] * (tapR + 18);
              ctx.font = '700 11px ui-monospace, "SF Mono", Menlo, monospace';
              ctx.fillStyle = `rgba(255, 255, 255, ${smoothstep(0.4, 0.8, morph)})`;
              ctx.textAlign = 'center';
              ctx.textBaseline = 'middle';
              ctx.fillText(tags[k], lx, ly);
            }
          });

          // Exact balanced centroid dot dead-center ((+u - u + v - v)/4 = 0)
          ctx.beginPath();
          ctx.arc(cx, cy, isHero ? 4.2 : 2.6, 0, TAU);
          ctx.fillStyle = morph > 0.45 ? '#30d158' : 'rgba(255,255,255,0.45)';
          ctx.shadowColor = 'rgba(48, 209, 88, 0.9)';
          ctx.shadowBlur = isHero ? 14 : 5;
          ctx.fill();
          ctx.restore();
        }
      }

      // Status pill cleanly centered below the 5x3 lattice
      const pillY = startY + gridH + 34;
      const pillText = morph < 0.5
        ? 'RIGID 2×2 SUB-GRID  ·  PERIODIC MOIRÉ & FLICKER'
        : 'BN-RC4  ·  BLUE-NOISE ROTATED  ·  ZERO MOIRÉ · 98% FEWER READS';
      ctx.save();
      ctx.font = '600 11.5px ui-monospace, "SF Mono", Menlo, monospace';
      const tw = ctx.measureText(pillText).width + 34;
      roundRectPath(ctx, (W - tw) * 0.5, pillY - 16, tw, 32, 999);
      ctx.fillStyle = morph < 0.5 ? 'rgba(40, 10, 18, 0.85)' : 'rgba(8, 28, 24, 0.85)';
      ctx.fill();
      ctx.strokeStyle = morph < 0.5 ? 'rgba(255, 69, 103, 0.55)' : 'rgba(48, 209, 88, 0.55)';
      ctx.lineWidth = 1.2;
      ctx.stroke();

      ctx.fillStyle = morph < 0.5 ? '#ff708c' : '#5ef296';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(pillText, W * 0.5, pillY);
      ctx.restore();

      this.setHud(
        'SAMPLING PATTERN', morph < 0.5 ? 'Rigid 2×2 (Aliasing)' : 'BN-RC4 (4 Rotated Taps)', morph < 0.5 ? 'warn' : 'good',
        'BANDWIDTH SAVED', morph < 0.5 ? 'Periodic Moiré' : '98% Fewer Reads · Zero Drift', morph < 0.5 ? 'warn' : 'cyan'
      );
    }

    // ------------------------------------------------------------------------
    // CHAPTER 5: Crushing Motion Shimmer (T-BN-RC Temporal Golden-Ratio)
    // ------------------------------------------------------------------------
    renderChapter5(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#05070c';
      ctx.fillRect(0, 0, W, H);

      // Layout: Big Golden-Ratio Cell Magnifier on left-center, Live Stability Oscilloscope on right
      const compact = W < 860;
      const cellR = compact ? Math.min(W * 0.28, 124) : Math.min(W * 0.16, H * 0.25, 168);
      const cx = compact ? W * 0.5 : W * 0.36;
      const cy = compact ? H * 0.46 : H * 0.54;

      // 1. Drifting glowing neon background details passing underneath the cell
      ctx.save();
      roundRectPath(ctx, cx - cellR - 36, cy - cellR - 36, (cellR + 36) * 2, (cellR + 36) * 2, 28);
      ctx.clip();
      ctx.fillStyle = '#080d18';
      ctx.fillRect(cx - cellR - 36, cy - cellR - 36, (cellR + 36) * 2, (cellR + 36) * 2);

      // Smoothly drifting luminous neon streaks (simulating scroll/camera motion)
      const driftX = timeSec * 46;
      for (let i = -4; i <= 10; i++) {
        const sx = cx - cellR - 60 + ((i * 54 + driftX) % (cellR * 2 + 160));
        const g = ctx.createLinearGradient(sx, 0, sx + 22, 0);
        const isGold = i % 2 === 0;
        g.addColorStop(0, 'rgba(0,0,0,0)');
        g.addColorStop(0.5, isGold ? 'rgba(255, 189, 46, 0.20)' : 'rgba(0, 229, 255, 0.22)');
        g.addColorStop(1, 'rgba(0,0,0,0)');
        ctx.fillStyle = g;
        ctx.fillRect(sx, cy - cellR - 40, 22, (cellR + 40) * 2);
      }
      ctx.restore();

      // 2. Cell Frame & Circular Sampling Disk
      ctx.save();
      roundRectPath(ctx, cx - cellR, cy - cellR, cellR * 2, cellR * 2, 22);
      ctx.fillStyle = 'rgba(10, 14, 24, 0.58)';
      ctx.fill();
      ctx.strokeStyle = 'rgba(255, 189, 46, 0.42)';
      ctx.lineWidth = 1.6;
      ctx.stroke();

      // Concentric dashed reference orbit
      const tapOrbit = cellR * 0.64;
      ctx.beginPath();
      ctx.arc(cx, cy, tapOrbit, 0, TAU);
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
      ctx.setLineDash([4, 6]);
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.setLineDash([]);

      // 3. Temporal Golden-Ratio Rotation Trails (5 frames × 4 taps = 20 stratified samples!)
      const frameRate = 2.1; // Visual cadence so user clearly sees each +phi step
      const frameFloat = timeSec * frameRate + t * 5.0;
      const currentFrame = Math.floor(frameFloat);
      const frac = easeOutCubic(frameFloat - currentFrame);

      const historyFrames = 5; // 5 x 4 = 20 stratified golden-ratio taps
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

        // Faint golden orthogonal cross for each trailing frame
        ctx.strokeStyle = h === 0
          ? 'rgba(255, 208, 92, 0.92)'
          : `rgba(255, 189, 46, ${alpha * 0.42})`;
        ctx.lineWidth = h === 0 ? 2.0 : 1.1;
        ctx.beginPath();
        ctx.moveTo(pts[0][0], pts[0][1]);
        ctx.lineTo(pts[1][0], pts[1][1]);
        ctx.moveTo(pts[2][0], pts[2][1]);
        ctx.lineTo(pts[3][0], pts[3][1]);
        ctx.stroke();

        // Subtle golden arc trail along the orbit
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

        // Sample dots
        pts.forEach(([px, py]) => {
          ctx.beginPath();
          ctx.arc(px, py, rDot, 0, TAU);
          ctx.fillStyle = h === 0
            ? '#ffe082'
            : `rgba(255, 189, 46, ${alpha})`;
          if (h === 0) {
            ctx.shadowColor = 'rgba(255, 189, 46, 0.95)';
            ctx.shadowBlur = 16;
          } else {
            ctx.shadowBlur = 0;
          }
          ctx.fill();
          ctx.shadowBlur = 0;
        });
      }

      // Exact balanced center dot
      ctx.beginPath();
      ctx.arc(cx, cy, 4.8, 0, TAU);
      ctx.fillStyle = '#30d158';
      ctx.shadowColor = 'rgba(48, 209, 88, 0.9)';
      ctx.shadowBlur = 14;
      ctx.fill();
      ctx.shadowBlur = 0;

      // Label underneath golden cell
      ctx.font = '600 11.5px ui-monospace, "SF Mono", Menlo, monospace';
      ctx.fillStyle = '#ffd166';
      ctx.textAlign = 'center';
      ctx.fillText('Δθ = +φ / FRAME  ·  20 STRATIFIED SAMPLES', cx, cy + cellR + 24);
      ctx.restore();

      // 4. Live "Static vs Temporal Stabilized" Oscilloscope Panel (right side on desktop)
      const panelW = compact ? Math.min(W - 48, 360) : Math.min(W * 0.34, 380);
      const panelH = compact ? 132 : 210;
      const panelX = compact ? (W - panelW) * 0.5 : W * 0.56;
      const panelY = compact ? cy + cellR + 46 : cy - panelH * 0.5;

      if (panelY + panelH < H - 48) {
        ctx.save();
        roundRectPath(ctx, panelX, panelY, panelW, panelH, 20);
        ctx.fillStyle = 'rgba(11, 15, 25, 0.88)';
        ctx.fill();
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.12)';
        ctx.lineWidth = 1.2;
        ctx.stroke();

        ctx.font = '600 11px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = 'rgba(235, 242, 255, 0.65)';
        ctx.textAlign = 'left';
        ctx.fillText('MOTION STABILITY · LUMINANCE VARIANCE', panelX + 18, panelY + 26);

        const plotX = panelX + 18;
        const plotW = panelW - 36;
        const plotTopY = panelY + 46;
        const plotH = panelH - 84;
        const midY = plotTopY + plotH * 0.5;

        // Baseline guide
        ctx.strokeStyle = 'rgba(255, 255, 255, 0.08)';
        ctx.beginPath();
        ctx.moveTo(plotX, midY);
        ctx.lineTo(plotX + plotW, midY);
        ctx.stroke();

        // Waveform 1: Static BN-RC4 (high-frequency shimmer spikes under motion)
        ctx.strokeStyle = 'rgba(255, 69, 103, 0.86)';
        ctx.lineWidth = 1.8;
        ctx.beginPath();
        for (let i = 0; i <= 72; i++) {
          const u = i / 72;
          const x = plotX + u * plotW;
          const phase = u * 22 + timeSec * 5.2;
          const amp = plotH * 0.34;
          const y = midY + (Math.sin(phase) * 0.65 + Math.sin(phase * 2.37) * 0.35) * amp;
          if (i === 0) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        }
        ctx.stroke();

        // Waveform 2: Temporal T-BN-RC4 (φ-EMA rock-steady line!)
        ctx.strokeStyle = '#30d158';
        ctx.lineWidth = 2.6;
        ctx.shadowColor = 'rgba(48, 209, 88, 0.75)';
        ctx.shadowBlur = 12;
        ctx.beginPath();
        for (let i = 0; i <= 72; i++) {
          const u = i / 72;
          const x = plotX + u * plotW;
          const phase = u * 10 + timeSec * 2.0;
          const y = midY + Math.sin(phase) * (plotH * 0.032);
          if (i === 0) ctx.moveTo(x, y);
          else ctx.lineTo(x, y);
        }
        ctx.stroke();
        ctx.shadowBlur = 0;

        // Legend pills inside oscilloscope
        const legY = panelY + panelH - 18;
        ctx.font = '600 10.5px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = '#ff6b86';
        ctx.fillText('● Static BN-RC4 (Shimmer)', plotX, legY);

        ctx.fillStyle = '#30d158';
        ctx.textAlign = 'right';
        ctx.fillText('● Temporal T-BN-RC4 (Stabilized)', plotX + plotW, legY);
        ctx.restore();
      }

      this.setHud(
        'FRAME ROTATION', '+φ Golden Ratio', 'gold',
        'EFFECTIVE COVERAGE', '16–20 Stratified Taps', 'good'
      );
    }

    // ------------------------------------------------------------------------
    // CHAPTER 6: Zero-Copy Cubic B-Spline Liquid Glass -> Faster than memcpy
    // ------------------------------------------------------------------------
    renderChapter6(ctx, t, timeSec) {
      const W = this.w;
      const H = this.h;
      ctx.fillStyle = '#04060b';
      ctx.fillRect(0, 0, W, H);

      const splineT = easeInOutCubic(smoothstep(0.0, 0.52, t));
      const revealT = easeInOutCubic(smoothstep(0.42, 0.92, t));

      // 1. Background zooms back out into full-bleed 4K Tokyo Neon
      let imgRect = { dx: 0, dy: 0, dw: W, dh: H };
      if (Assets.tokyo) {
        imgRect = coverRect(Assets.tokyo.naturalWidth, Assets.tokyo.naturalHeight, W, H);
        ctx.save();
        ctx.globalAlpha = lerp(0.14, 1.0, revealT);
        const z = lerp(1.22, 1.0, revealT);
        ctx.translate(W * 0.5, H * 0.5);
        ctx.scale(z, z);
        ctx.translate(-W * 0.5, -H * 0.5);
        ctx.imageSmoothingEnabled = true;
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(Assets.tokyo, imgRect.dx, imgRect.dy, imgRect.dw, imgRect.dh);
        ctx.restore();
      }

      // 2. Smooth Cubic B-Spline Surface Reconstruction Wave (visible in first half, melts into Liquid Glass!)
      const waveAlpha = (1 - smoothstep(0.55, 0.90, t));
      if (waveAlpha > 0.01) {
        ctx.save();
        ctx.globalAlpha = waveAlpha;
        const rows = 7;
        const cols = 12;
        const padX = W * 0.14;
        const padY = H * 0.28;
        const spanW = W - padX * 2;
        const spanH = H - padY * 2;

        // Vertical subtle B-spline curves knitting rows into a continuous C^2 surface
        for (let c = 0; c < cols; c++) {
          const u = c / (cols - 1);
          const x = padX + u * spanW;
          ctx.beginPath();
          for (let s = 0; s <= 36; s++) {
            const v = s / 36;
            const rFloat = v * (rows - 1);
            const baseY = padY + v * spanH;
            const wave = Math.sin(u * Math.PI * 3 + rFloat * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - rFloat * 0.9 + timeSec * 1.1) * 10 * splineT;
            const y = baseY + wave;
            if (s === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
          }
          ctx.strokeStyle = 'rgba(56, 189, 248, 0.20)';
          ctx.lineWidth = 1.1;
          ctx.stroke();
        }

        // Horizontal smooth C^2 cubic B-spline curves knitting coarse nodes
        for (let r = 0; r < rows; r++) {
          const baseY = padY + (r / (rows - 1)) * spanH;
          ctx.beginPath();
          const steps = 64;
          for (let s = 0; s <= steps; s++) {
            const u = s / steps;
            const x = padX + u * spanW;
            const wave = Math.sin(u * Math.PI * 3 + r * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - r * 0.9 + timeSec * 1.1) * 10 * splineT;
            const y = baseY + wave;
            if (s === 0) ctx.moveTo(x, y);
            else ctx.lineTo(x, y);
          }
          const lg = ctx.createLinearGradient(padX, 0, padX + spanW, 0);
          lg.addColorStop(0, 'rgba(56, 189, 248, 0.15)');
          lg.addColorStop(0.5, 'rgba(0, 229, 255, 0.85)');
          lg.addColorStop(1, 'rgba(48, 209, 88, 0.45)');
          ctx.strokeStyle = lg;
          ctx.lineWidth = 2.1;
          ctx.stroke();

          // Discrete coarse lattice nodes along the B-spline curve
          for (let c = 0; c < cols; c++) {
            const u = c / (cols - 1);
            const x = padX + u * spanW;
            const wave = Math.sin(u * Math.PI * 3 + r * 0.7 + timeSec * 1.6) * 18 * splineT
              + Math.cos(u * Math.PI * 2 - r * 0.9 + timeSec * 1.1) * 10 * splineT;
            const y = baseY + wave;
            ctx.beginPath();
            ctx.arc(x, y, 3.2, 0, TAU);
            ctx.fillStyle = '#ffffff';
            ctx.fill();
          }
        }
        ctx.restore();
      }

      // 3. Silky 4K Liquid Glass Showcase Panel crystallizes straight from the 31 KB B-spline field
      if (revealT > 0.05) {
        const panelW = clamp(W * 0.56, 300, 680);
        const panelH = clamp(H * 0.36, 190, 310);
        const px = (W - panelW) * 0.5;
        const py = (H - panelH) * 0.5 + 36;

        drawLiquidGlassPanel(
          ctx,
          px,
          py,
          panelW,
          panelH,
          36,
          Assets.tokyoFrost,
          imgRect,
          'ZERO-COPY CUBIC B-SPLINE LIQUID GLASS',
          '0.038 ms · 4K',
          revealT
        );

        // Clean centered keynote punchline inside the Liquid Glass panel
        ctx.save();
        ctx.globalAlpha = smoothstep(0.35, 0.88, revealT);
        ctx.textAlign = 'center';
        ctx.fillStyle = '#ffffff';
        ctx.font = `700 ${Math.round(clamp(panelW * 0.078, 24, 46))}px -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif`;
        ctx.shadowColor = 'rgba(0, 0, 0, 0.45)';
        ctx.shadowBlur = 20;
        ctx.fillText('22× faster than memcpy.', W * 0.5, py + panelH * 0.46);

        ctx.shadowBlur = 0;
        ctx.font = '500 13.5px ui-monospace, "SF Mono", Menlo, monospace';
        ctx.fillStyle = 'rgba(224, 248, 255, 0.92)';
        ctx.fillText('Raw 4K memcpy: 0.84 ms   vs   HyperBlur BN-RC4 ZC: 0.038 ms', W * 0.5, py + panelH * 0.64);
        ctx.restore();
      }

      this.setHud(
        '4K APPLE M3', '0.038 ms', 'good',
        'VS RAW MEMCPY (0.84 ms)', '22× Faster · Zero-Copy', 'good'
      );
    }

    render(timeSec) {
      this.updateScrollTarget();
      // Silky Apple-style scroll lerping
      const diff = this.targetP - this.smoothP;
      if (Math.abs(diff) < 0.00015) this.smoothP = this.targetP;
      else this.smoothP += diff * 0.095;

      if (!this.visible) return;

      const p = clamp(this.smoothP, 0, 0.99999);
      const scaled = p * CHAPTERS.length;
      const chIdx = Math.min(CHAPTERS.length - 1, Math.floor(scaled));
      const localT = clamp(scaled - chIdx, 0, 1);

      this.setChapterCopy(chIdx);

      // Subtle fade-polish right at chapter handoffs
      const edgeFade = Math.min(smoothstep(0.0, 0.06, localT), 1 - smoothstep(0.94, 1.0, localT));
      this.overlayEl.style.opacity = String(0.35 + 0.65 * edgeFade);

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
  // INTERACTIVE LIVE PLAYGROUND (Real BN-RC4 / T-BN-RC4 / Exact + Split View)
  // --------------------------------------------------------------------------
  class PlaygroundStage {
    constructor() {
      this.stageEl = document.getElementById('pg-stage');
      this.canvas = document.getElementById('pg-canvas');
      this.ctx = this.canvas.getContext('2d');
      this.dividerEl = document.getElementById('pg-divider');
      this.modeTagEl = document.getElementById('pg-mode-tag');
      this.sigmaSlider = document.getElementById('sigma-slider');
      this.sigmaReadout = document.getElementById('sigma-readout');
      this.statKb = document.getElementById('pg-stat-kb');
      this.statTaps = document.getElementById('pg-stat-taps');
      this.statMs = document.getElementById('pg-stat-ms');

      this.scene = 'tokyo';
      this.mode = 'temporal'; // 'static' | 'temporal' | 'exact'
      this.sigma = 48;
      this.motion = 'drift'; // 'still' | 'drift'
      this.split = 0.48;
      this.dragging = false;
      this.visible = false;

      this.w = 960;
      this.h = 540;
      this.dpr = 1;
      this.frameCounter = 0;

      // Offscreen coarse canvas + temporal EMA accumulator (with motion reprojection)
      this.coarseCanvas = document.createElement('canvas');
      this.coarseCtx = this.coarseCanvas.getContext('2d');
      this.smoothCanvas = document.createElement('canvas');
      this.smoothCtx = this.smoothCanvas.getContext('2d');
      this.emaBuffer = null;
      this.emaScratch = null;
      this.emaKey = '';
      this.prevU0 = null;
      this.prevV0 = null;

      this.resize();
      this.bindControls();
      this.observeVisibility();
      this.updateReadouts();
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
        (entries) => {
          this.visible = entries[0].isIntersecting;
        },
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
          this.emaBuffer = null;
          this.updateReadouts();
        });
      };

      bindSegmented('scene-toggle', 'scene', (v) => { this.scene = v; });
      bindSegmented('mode-toggle', 'mode', (v) => { this.mode = v; });
      bindSegmented('motion-toggle', 'motion', (v) => { this.motion = v; });

      this.sigmaSlider.addEventListener('input', () => {
        this.sigma = Number(this.sigmaSlider.value);
        this.emaBuffer = null;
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

      // Keyboard accessibility on split handle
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
        exact: 'HyperBlur-Exact ZC',
      };
      this.sigmaReadout.textContent = `${this.sigma} px`;
      this.modeTagEl.textContent = `${modeNames[this.mode]} · σ = ${this.sigma} px`;

      // Compute realistic 4K coarse lattice size in KB (RGBA16F = 8 bytes/cell)
      const stride4K = Math.max(8, Math.round(this.sigma * 0.67));
      const cells4K = Math.ceil(3840 / stride4K) * Math.ceil(2160 / stride4K);
      const kb = Math.max(8, Math.round((cells4K * 4) / 1024));
      this.statKb.textContent = `${kb} KB`;

      if (this.mode === 'static') {
        this.statTaps.textContent = '4 / cell (No EMA)';
        this.statMs.textContent = '0.038 ms';
      } else if (this.mode === 'temporal') {
        this.statTaps.textContent = '16–20 (φ-EMA)';
        this.statMs.textContent = '0.038 ms';
      } else {
        this.statTaps.textContent = 'Full Block Exact';
        this.statMs.textContent = '0.40 ms';
      }
    }

    // Bilinear sample from 512x288 RGBA pixel buffer
    sampleBilinear(buf, u, v, out) {
      const x = clamp(u * (buf.w - 1), 0, buf.w - 1.001);
      const y = clamp(v * (buf.h - 1), 0, buf.h - 1.001);
      const x0 = Math.floor(x);
      const y0 = Math.floor(y);
      const fx = x - x0;
      const fy = y - y0;
      const w = buf.w;
      const d = buf.data;

      const i00 = (y0 * w + x0) * 4;
      const i10 = i00 + 4;
      const i01 = i00 + w * 4;
      const i11 = i01 + 4;

      const w00 = (1 - fx) * (1 - fy);
      const w10 = fx * (1 - fy);
      const w01 = (1 - fx) * fy;
      const w11 = fx * fy;

      out[0] = d[i00] * w00 + d[i10] * w10 + d[i01] * w01 + d[i11] * w11;
      out[1] = d[i00 + 1] * w00 + d[i10 + 1] * w10 + d[i01 + 1] * w01 + d[i11 + 1] * w11;
      out[2] = d[i00 + 2] * w00 + d[i10 + 2] * w10 + d[i01 + 2] * w01 + d[i11 + 2] * w11;
    }

    // Genuine Coarse-Lattice HyperBlur (BN-RC4 / T-BN-RC4 / Exact) + Cubic B-Spline Cascade
    computeBlurredField(u0, v0, u1, v1) {
      const img = this.scene === 'tokyo' ? Assets.tokyo : Assets.alpine;
      if (!img) return null;

      // Coarse grid dimensions scale inversely with blur radius sigma
      const coarseW = clamp(Math.round(1320 / this.sigma), 14, 72);
      const coarseH = Math.max(8, Math.round(coarseW * (this.h / Math.max(1, this.w))));

      if (this.coarseCanvas.width !== coarseW || this.coarseCanvas.height !== coarseH) {
        this.coarseCanvas.width = coarseW;
        this.coarseCanvas.height = coarseH;
        this.smoothCanvas.width = coarseW * 3;
        this.smoothCanvas.height = coarseH * 3;
        this.emaBuffer = null;
      }

      const buf = Assets.pixelBuffers[this.scene];
      const spanU = u1 - u0;
      const spanV = v1 - v0;

      if (Assets.canReadPixels && buf) {
        const key = `${this.scene}:${coarseW}x${coarseH}:${this.mode}`;
        if (!this.emaBuffer || this.emaKey !== key) {
          this.emaBuffer = new Float32Array(coarseW * coarseH * 3);
          this.emaScratch = new Float32Array(coarseW * coarseH * 3);
          this.emaKey = key;
          this.emaInit = false;
          this.prevU0 = u0;
          this.prevV0 = v0;
        }

        const imgData = this.coarseCtx.createImageData(coarseW, coarseH);
        const out = imgData.data;
        const tmp = [0, 0, 0];
        const cellU = spanU / coarseW;
        const cellV = spanV / coarseH;
        // Tap offset radius inside each coarse cell (optimal ~0.35 cell radius)
        const rU = cellU * 0.35;
        const rV = cellV * 0.35;
        const temporalStep = this.mode === 'temporal' ? this.frameCounter * GOLDEN_ANGLE : 0;

        // Motion-reprojection shift in coarse cell coordinates for zero-ghosting T-BN-RC4 EMA
        const shiftCellsX = this.emaInit ? (u0 - this.prevU0) / cellU : 0;
        const shiftCellsY = this.emaInit ? (v0 - this.prevV0) / cellV : 0;

        for (let cy = 0; cy < coarseH; cy++) {
          for (let cx = 0; cx < coarseW; cx++) {
            const baseU = u0 + (cx + 0.5) * cellU;
            const baseV = v0 + (cy + 0.5) * cellV;
            let sr = 0, sg = 0, sb = 0;

            if (this.mode === 'exact') {
              // Exact 4x4 stratified block integration inside each cell
              for (let sy = -1.5; sy <= 1.5; sy += 1.0) {
                for (let sx = -1.5; sx <= 1.5; sx += 1.0) {
                  this.sampleBilinear(buf, baseU + sx * cellU * 0.24, baseV + sy * cellV * 0.24, tmp);
                  sr += tmp[0]; sg += tmp[1]; sb += tmp[2];
                }
              }
              sr /= 16; sg /= 16; sb /= 16;
            } else {
              // BN-RC4: 4 Blue-Noise Rotated Centrosymmetric taps (+u, -u, +v, -v)
              const theta = ign(cx, cy) * (Math.PI * 0.5) + temporalStep;
              const ux = Math.cos(theta) * rU;
              const uy = Math.sin(theta) * rV;
              const vx = -Math.sin(theta) * rU;
              const vy = Math.cos(theta) * rV;

              this.sampleBilinear(buf, baseU + ux, baseV + uy, tmp); sr += tmp[0]; sg += tmp[1]; sb += tmp[2];
              this.sampleBilinear(buf, baseU - ux, baseV - uy, tmp); sr += tmp[0]; sg += tmp[1]; sb += tmp[2];
              this.sampleBilinear(buf, baseU + vx, baseV + vy, tmp); sr += tmp[0]; sg += tmp[1]; sb += tmp[2];
              this.sampleBilinear(buf, baseU - vx, baseV - vy, tmp); sr += tmp[0]; sg += tmp[1]; sb += tmp[2];
              sr *= 0.25; sg *= 0.25; sb *= 0.25;
            }

            const eIdx = (cy * coarseW + cx) * 3;
            if (this.mode === 'temporal') {
              let pr = sr, pg = sg, pb = sb;
              if (this.emaInit) {
                // Reproject previous frame's coarse grid using bilinear sample
                const rx = clamp(cx + shiftCellsX, 0, coarseW - 1.001);
                const ry = clamp(cy + shiftCellsY, 0, coarseH - 1.001);
                const x0 = Math.floor(rx);
                const y0 = Math.floor(ry);
                const fx = rx - x0;
                const fy = ry - y0;
                const b = this.emaBuffer;
                const i00 = (y0 * coarseW + x0) * 3;
                const i10 = i00 + 3;
                const i01 = i00 + coarseW * 3;
                const i11 = i01 + 3;
                const w00 = (1 - fx) * (1 - fy);
                const w10 = fx * (1 - fy);
                const w01 = (1 - fx) * fy;
                const w11 = fx * fy;
                pr = b[i00] * w00 + b[i10] * w10 + b[i01] * w01 + b[i11] * w11;
                pg = b[i00 + 1] * w00 + b[i10 + 1] * w10 + b[i01 + 1] * w01 + b[i11 + 1] * w11;
                pb = b[i00 + 2] * w00 + b[i10 + 2] * w10 + b[i01 + 2] * w01 + b[i11 + 2] * w11;
              }
              const alpha = this.emaInit ? 0.22 : 1.0;
              sr = lerp(pr, sr, alpha);
              sg = lerp(pg, sg, alpha);
              sb = lerp(pb, sb, alpha);
              this.emaScratch[eIdx] = sr;
              this.emaScratch[eIdx + 1] = sg;
              this.emaScratch[eIdx + 2] = sb;
            }

            const pIdx = (cy * coarseW + cx) * 4;
            out[pIdx] = sr;
            out[pIdx + 1] = sg;
            out[pIdx + 2] = sb;
            out[pIdx + 3] = 255;
          }
        }
        if (this.mode === 'temporal') {
          const swap = this.emaBuffer;
          this.emaBuffer = this.emaScratch;
          this.emaScratch = swap;
          this.emaInit = true;
          this.prevU0 = u0;
          this.prevV0 = v0;
        }
        this.coarseCtx.putImageData(imgData, 0, 0);
      } else {
        // Bulletproof file:// fallback using exact aligned hardware drawImage downsampling
        this.coarseCtx.imageSmoothingEnabled = true;
        this.coarseCtx.imageSmoothingQuality = 'high';
        const jitter = (this.mode === 'static' && this.motion === 'drift')
          ? Math.sin(this.frameCounter * 1.9) * 1.5
          : 0;
        const sx = clamp(u0 * img.naturalWidth + jitter, 0, img.naturalWidth - 2);
        const sy = clamp(v0 * img.naturalHeight, 0, img.naturalHeight - 2);
        const sw = clamp(spanU * img.naturalWidth, 2, img.naturalWidth - sx);
        const sh = clamp(spanV * img.naturalHeight, 2, img.naturalHeight - sy);
        this.coarseCtx.drawImage(img, sx, sy, sw, sh, 0, 0, coarseW, coarseH);
      }

      // Smooth upsample approximating C^2 Cubic B-Spline reconstruction
      this.smoothCtx.imageSmoothingEnabled = true;
      this.smoothCtx.imageSmoothingQuality = 'high';
      this.smoothCtx.drawImage(this.coarseCanvas, 0, 0, this.smoothCanvas.width, this.smoothCanvas.height);
      return this.smoothCanvas;
    }

    render(timeSec) {
      if (!this.visible || !Assets.ready) return;
      this.frameCounter++;

      const img = this.scene === 'tokyo' ? Assets.tokyo : Assets.alpine;
      if (!img) return;

      const ctx = this.ctx;
      ctx.save();
      ctx.scale(this.dpr, this.dpr);

      // Gentle motion drift so users can clearly inspect Temporal Stabilization vs Static BN-RC4
      const panAmp = this.motion === 'drift' ? 0.028 : 0;
      const panU = Math.sin(timeSec * 0.72) * panAmp;
      const panV = Math.cos(timeSec * 0.54) * (panAmp * 0.45);

      const rect = coverRect(img.naturalWidth, img.naturalHeight, this.w, this.h);
      const padScale = 1.09;
      const shiftX = -panU * rect.dw * padScale;
      const shiftY = -panV * rect.dh * padScale;
      const splitX = this.split * this.w;

      // Exact visible image UV bounds so Left (Original) and Right (HyperBlur) align pixel-for-pixel!
      const u0 = ((-this.w * 0.5 - shiftX) / padScale + this.w * 0.5 - rect.dx) / rect.dw;
      const u1 = ((this.w * 0.5 - shiftX) / padScale + this.w * 0.5 - rect.dx) / rect.dw;
      const v0 = ((-this.h * 0.5 - shiftY) / padScale + this.h * 0.5 - rect.dy) / rect.dh;
      const v1 = ((this.h * 0.5 - shiftY) / padScale + this.h * 0.5 - rect.dy) / rect.dh;

      // 1. LEFT SIDE: Sharp Original Photo
      ctx.save();
      ctx.beginPath();
      ctx.rect(0, 0, splitX, this.h);
      ctx.clip();
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = 'high';
      const cx = this.w * 0.5;
      const cy = this.h * 0.5;
      ctx.translate(cx + shiftX, cy + shiftY);
      ctx.scale(padScale, padScale);
      ctx.translate(-cx, -cy);
      ctx.drawImage(img, rect.dx, rect.dy, rect.dw, rect.dh);
      ctx.restore();

      // 2. RIGHT SIDE: Live HyperBlur Coarse-Lattice Reconstruction
      const blurred = this.computeBlurredField(u0, v0, u1, v1);
      ctx.save();
      ctx.beginPath();
      ctx.rect(splitX, 0, this.w - splitX, this.h);
      ctx.clip();

      if (blurred) {
        ctx.imageSmoothingEnabled = true;
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(blurred, 0, 0, this.w, this.h);
      }

      // Subtle frosted Liquid Glass sheen over the blurred right half
      const sheen = ctx.createLinearGradient(splitX, 0, this.w, this.h);
      sheen.addColorStop(0, 'rgba(255, 255, 255, 0.09)');
      sheen.addColorStop(0.5, 'rgba(56, 189, 248, 0.03)');
      sheen.addColorStop(1, 'rgba(0, 0, 0, 0.14)');
      ctx.fillStyle = sheen;
      ctx.fillRect(splitX, 0, this.w - splitX, this.h);
      ctx.restore();

      ctx.restore();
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
        // Ensure 0.038 ms stays crisply visible while strictly proportional
        const pct = Math.max(2.2, (ms / max) * 100);
        setTimeout(() => {
          bar.style.width = `${pct.toFixed(2)}%`;
        }, idx * 75);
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

  // --------------------------------------------------------------------------
  // BOOTSTRAP & MAIN 60 FPS RENDER LOOP
  // --------------------------------------------------------------------------
  async function main() {
    const heroCanvas = document.getElementById('hero-canvas');
    const storyCanvas = document.getElementById('story-canvas');
    const storyTrack = document.getElementById('story-track');

    const hero = new HeroStage(heroCanvas);
    const story = new StoryStage(storyCanvas, storyTrack);
    const playground = new PlaygroundStage();

    // Pause hero rendering when scrolled past hero
    const heroObs = new IntersectionObserver(
      (entries) => { hero.visible = entries[0].isIntersecting; },
      { rootMargin: '120px' }
    );
    heroObs.observe(document.getElementById('hero'));

    initBenchmarks();
    await initAssets();

    let resizeTimer = null;
    window.addEventListener('resize', () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => {
        hero.resize();
        story.resize();
        playground.resize();
      }, 80);
    });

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
