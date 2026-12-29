# HyperBlur 0.2 baseline measurements

These tests cover the early sampler. [Current measurements](../../RESULTS.md) use the updated implementation.

### The clearest visual failure

I moved a set of thin vertical lines across a 32-pixel grid, one pixel at a time. The correct average stayed constant. The two sparse native methods dropped **every line** at four offsets and made them several times too bright at others. This is a deliberately difficult input designed to test the guarantee. It does not estimate typical photo quality.

![Mean brightness versus line offset for the native methods](stripes.svg)

[Measured values for all 32 offsets](stripes.csv) · [Experiment generator](compare.py) · [Chart source](plot_stripes.py)

## 1. What survives an equal-output comparison

I repeated the repository's standalone suite and reproduced its σ=64 quality numbers, including 56.43 dB for MPS, 45.89 for dense, 42.37 for eight samples and 40.00 for four. In the [saved replay](verify.txt) MPS took 1.0480 ms, the four-sample prepass 0.0400 ms and the full four-sample output 0.4726 ms. That is a real difference in GPU work. Individual timings vary.

For the [additional experiment](compare.py) I kept the repository's kernels and synthetic scene, included the last partial tile, corrected reconstruction coordinates for S=32, used the same RGBA8 input for the FP32 reference, and scored the whole frame. I also timed a native blit and the repository's box-chain prepass. The unmodified results are preserved separately.

**Apple M3, 3840 × 2160 RGBA8, σ=64 physical pixels.** Median of three run medians in milliseconds. Quality is full-image RGB PSNR against the harness's normalized, clamped, finite ±3σ separable FP32 reference. Higher PSNR is better. The last column is the ratio of pixel RMSE to MPS's error against that same reference.

| Method | Prepass only | Full image | Full range | Speed vs MPS, full | PSNR, dB | Relative RMSE |
|---|---:|---:|---:|---:|---:|---:|
| Apple MPS | — | 1.2065 | 1.1093–1.2672 | 1.00× | 56.83 | 1.00× |
| Repository box chain + residual | 0.6383 | 1.0726 | 1.0610–1.2482 | 1.12× | 54.90 | 1.25× |
| Dense native “Exact” | 0.3729 | 0.8062 | 0.7960–0.8780 | 1.50× | 55.31 | 1.19× |
| Static BN-RC8 | 0.0798 | 0.5142 | 0.5119–0.5154 | 2.35× | 46.27 | 3.37× |
| Static BN-RC4 | 0.0416 | 0.4829 | 0.4770–0.5594 | 2.50× | 41.78 | 5.66× |

[Trial 1](trial-1.txt) · [Trial 2](trial-2.txt) · [Trial 3](trial-3.txt) · [Arithmetic](check_math.py). In the raw printouts the inherited ratio columns always use **full** baselines, even on prepass rows. Compare prepass rows to each other manually.

- The four-sample ratio falls from about **29×** comparing a prepass to full MPS to **2.50×** for two finished images. Both return 4K in the latter comparison, with appreciably different fidelity. The RMSE ratio is `10^((56.83−41.78)/20)`. It says nothing by itself about perceptual severity.
- The dense prepass is **1.71×** faster than the box-chain prepass, with similar reconstructed quality here. This looks like the strongest practical finding. It combines changes to reduction, pass count, and precision. It does not isolate the shuffle instruction's effect.
- Native blit took 0.77975 ms and compute copy 0.7920 ms at the median. The sparse full output really did beat this blit by about 1.61× while skipping most input samples. Dense full output was slightly slower than the blit.
- This is one repeatedly processed synthetic image, one machine, a fixed kernel order and GPU timestamps. No changing input, display, allocation lifecycle, Flutter rendering, or end-to-end frame pacing is represented. The three-run range is descriptive. Three runs are too few for broad hardware claims. Apple also describes MPS Gaussian blur as an approximation. [Apple documentation](https://developer.apple.com/documentation/metalperformanceshaders/mpsimagegaussianblur)

## 2. Where the headline speedups come from

README lines 5–11, benchmark abstract, §5.10, benchmark summary. “ZeroCopy” means that the timer stops with a coarse image. The consumer still has to reconstruct and composite pixels. This can be a valuable API if the next stage already shades those pixels. A fair comparison gives competing methods the same opportunity, including shared low-resolution outputs.

| Public number | What the supplied results actually support |
|---|---|
| iPhone 16 Pro 45× | 1.6806 / 0.0373 = 45.1. Native full MPS versus **static prepass**. Temporal is 0.0695 ms. No matching phone quality score, full sparse output, or Flutter frame time in that table. |
| Pixel 9 Pro 150× | 126.4583 / 0.8433 ≈ 150. Full separable versus static prepass. The repository's 4.8124 ms multiscale baseline already reduces the ratio to 5.71× even before charging the sparse consumer. |
| NVIDIA L4 0.0113 ms, 780× | CUDA summary compares a prepass with 8.7849 ms full separable. The static full output is 0.2376 ms, 36.98× versus separable and **1.72×** versus the 0.4086 ms box chain. Their PSNRs are 37.21 and 50.46 dB respectively. The 5K 1,172× uses the same asymmetry. |
| M3 0.0379 ms at 47.15 dB | §5.8 pairs 0.0379 with **40.00** dB on the standalone synthetic scene. **47.15** comes from the differently registered Dolomites experiment against MPS in §5.9. Dense 0.3926 ms similarly migrates from 45.89 to 54.01 dB. The combined row is not a single observed speed/quality point. |

Timer boundaries are visible in Metal, iOS, Android and CUDA. Static and temporal, full and coarse, different APIs, and CPU and GPU time need separate labels.

### The claimed “memory-copy roofline” is conditional

1. Equation 1 counts a complete uncompressed read and write. A 4K RGBA8 read and write total 66.3552 MB. To turn that into off-chip traffic requires assumptions about residency, compression, and where results must be stored. A measured texture copy is one implementation's throughput. It cannot set an inescapable 0.84–1.25 ms floor on unified GPUs. Even the baseline’s two M3 measurements differ by nearly 50%. The quoted 75.2 and 50.7 GiB/s should be about 73.43 and 49.46 GiB/s. Texture compression is a real confounder on supported configurations. [Apple texture optimization](https://developer.apple.com/documentation/metal/optimizing-texture-data)
2. The claimed break of **both** halves across the entire radius range contradicts the tier definitions. Tier 1 reads and writes a full frame. Tier 2 reads every input pixel. Tier 3 achieves its largest ratio by changing both requirements. In my [radius sweep](eval.txt) σ=3 took 1.7584 ms versus the suite's 0.7297 ms 4K copy. The sweep starts at 3 and tests eight discrete σ values. It cannot verify all of (0,128].
3. “Raw memcpy” is often a compute shader. See Metal, GLES, and CUDA. CUDA also converts pixel values and sets alpha. Distinguish a native transfer, a compute pass, and physical DRAM traffic.
4. Equation 17 infers read/write asymmetry from the result it seeks to explain, assumes sector counts, and predicts 24.5–36.8× against an observed 19.0–22.2×. No measured sectors, bytes, cache hit rates, or independently fitted dispatch costs establish that explanation. Buffer size alone cannot establish L2 residency. Temporal accumulation also **reads history**. Reusing the current neighborhood saves some reads.
5. A cold 33.18 MB 4K read in the L4 dense time of 0.0338 ms would require about **982 GB/s**, over three times the specified 300 GB/s. The same path takes 0.2888 ms at 5K, 8.54× longer for 1.78× the pixels. Reuse or a change of memory regime is plausible. Test rotating sources larger than cache and report counters before attributing this to DRAM. [NVIDIA L4 product brief](https://www.nvidia.com/content/dam/en-zz/Solutions/Data-Center/l4/PB-11316-001_v01.pdf#page=7)

## 3. What Flutter users actually get

The package description, library header, tier comments, usage guide and README examples need a common implementation matrix. There is no binding in the published Dart package to the native benchmark kernels. The archive rules exclude those directories.

| Entry point | Code path and consequence |
|---|---|
| Recommended `HyperBlurScope` | Capture renders the boundary at DPR/S. processCoarseCapture skips the downsample shader completely. At equal σ, **fast, balanced and exact use the same computation**. Temporal adds history blending, with default α=0.24, without the baseline’s varying sampler. Rendering a scene small does not guarantee the box prefilter used in the variance formula. |
| A `HyperBlur` or `HyperBlurGlass` inside a scope | Widget conversion uses the shared field. Apart from a disabled or nonpositive-σ return, the child's own σ, tier, linear-light choice and filter settings do not control the blur. It samples the designated background, so previously painted overlays cannot be expected to blur into each other. |
| Standalone glass, including the example | With default settings and σ greater than 6 the filter builder returns Flutter's built-in `ImageFilter.blur`. The large-radius fallback reimplements some tint and sheen, omitting saturation, linear-light and dithering behavior. The example's computed 4K grid is independent of the displayed rendering path. |
| Explicit processImage | The shader uses a fixed 45° four-point cross for fast, a 4×4 weighted grid for balanced and a 5×5 weighted grid for exact. Temporal rotates a fixed 0.30S ring with one changing phase. The advertised 8-tap dual ring, 12-tap triple ring and two evolving phases do not describe this code. |
| Reconstruction and residual | Reconstruction explicitly samples 4×4 = **16** values per pixel. The native four-bilinear optimization is a different implementation. The pipeline records offscreen images for horizontal and vertical residuals, plus temporal output as needed. It does avoid a separate full-size blurred image in the usual coarse case. |

### Reproduced correctness failures

The [test source](audit_probe_test.dart.txt) and [observations](probes.txt) use Flutter's test renderer. These probes print results and capture the exception so that all cases run. A green probe run only means it finished. The first test measures the coarse field directly. The second reads the displayed card.

1. **The “exact” recommendation for fine text is unsafe.** Put an opaque white vertical one-pixel line every 32 columns on black in a 512² input, σ=64, linear light off. At offset 4 every red value in the output field was **0**. At offset 8 every value was **58**. Both inputs average **7.96875**. A normalized wide Gaussian on the periodic interior gives almost 8 in both cases. Ordinary reconstruction of either constant field cannot recover the lost information. This experimentally concerns Dart `processImage`. The native dense kernel samples all pixels and is a separate case.
2. **Static content can stay stale.** With live updates off, the card rendered red and then blue, but stayed blue after replacements with green and magenta. didUpdateWidget misses background changes. The probe also found no frame scheduled immediately after `markNeedsCapture()` at idle. The callback needs a frame to run and the resulting field needs a repaint. Invalidate on relevant content, size and DPR changes, provide explicit invalidation for internal animation, and request a frame when idle. [Flutter scheduling contract](https://api.flutter.dev/flutter/scheduler/SchedulerBinding/addPostFrameCallback.html)
3. **Turning live updates on, off, on throws a debug exception.** The scope disposes and recreates a ticker using a single-ticker provider. Keep one ticker and start/stop it, or use a provider supporting multiple tickers. Add a regression test for repeated toggles and teardown.

### Additional implementation problems from source inspection

- **An opt-in effect can activate by accident.** Dart selects the “small” path at σ≤6 logical pixels. The shader selects it at σ≤6.5 physical pixels. At σ=4 on a 2× device the shader gets 8 and runs the Vogel disk on a supported engine even if stochastic mode was disabled. Use one unit and make the opt-in explicit.
- **The small and paired filters are approximations.** The code spaces the five samples per axis by up to 1.2σ. Combining two weights into one bilinear lookup is exact for adjacent texels with linear filtering. Once the pair's spacing exceeds one pixel, the identity fails. The standalone temporal tier also has no history loop.
- **The 13-tap guarantee is false.** Scale selection claims σ residual ≤1.90 and the residual shader claims over 99.7% retention. σ=8.5 gives 2.02587. σ=3.5 gives 3.5. In the latter case ±6 contains 93.76% of the discrete 1D mass and the normalized residual's effective σ is 2.97 before reconstruction. The current test uses a looser bound on selected inputs. Also account for cubic smoothing at S=1.
- **History can be stale or misregistered.** History reuse checks only dimensions, so a different scene, same-size scale/σ change, temporal mode restart or color encoding change can inherit old content. Scroll notifications request capture without supplying motion. The shift requires a controller. Fractional offsets in the temporal shader use a sampler with the default nearest filtering. Small motion can round away completely. Explicitly select linear sampling and test positive and negative subpixel shifts, occlusions and alpha edges. The channel-wise clamp can break premultiplied RGB ≤ alpha. [Flutter sampler API](https://api.flutter.dev/flutter/dart-ui/FragmentShader/setImageSampler.html)
- **Geometry has edge cases.** At DPR=1 and σ=512 the intended capture ratio is 1/256, clamped to 0.01 here. A 3840-wide capture is then 39 pixels for a field expecting 15. Position mapping transforms only the origin, assuming unscaled, axis-aligned cards. Post-frame capture also introduces age that stride and temporal blending can compound. The tier selector takes an absolute velocity for the threshold but uses signed velocity to choose temporal at low speed.
- **Renderer and fallback promises are too broad.** Usage notes conflate canvas shaders with `ImageFilter.shader`, which Flutter documents for Impeller. The filter shader lacks the documented OpenGL ES correction for an engine-supplied input texture. Verify orientation with an asymmetric image on that backend. Loading swallows both failures, caches null and can report successful warm-up. The card fallback draws tint alone. A standalone fallback can lose grading when unsupported outside the large-radius branch. [Flutter shader and filter documentation](https://docs.flutter.dev/ui/design/graphics/fragment-shaders)
- **Memory and color claims need qualification.** One RGBA8 field at 4K is 31.875 KiB at S=32, **126.56 KiB** for the README's σ=32 at DPR=1, or 31.64 MiB at S=1. Peak accounting must also include captures, temporaries and history. A repaint listener can avoid a rebuild on a field change. It still incurs capture, painting, sampling, clipping and blending. Squaring and square-rooting clamped RGB approximate gamma 2.0. They do not implement the piecewise sRGB transfer function or preserve HDR above 1. Scope explicitly records `linearLight: false`. Native opaque RGB results cannot establish transparent Flutter behavior.

## 4. Mathematical audit

### A counterexample that settles two central claims

Take the baseline’s own equations 7–8, S=32, and the infinite periodic image with white columns at x=0 mod 32 on black. Texel centers are at i+½. Even the larger ring has radius at most 0.420S. The closest possible tap lies at least `(0.5−0.420)×32−0.5 = 2.06` pixels from a white center. A bilinear tent has support of one pixel in that axis.

**Every tap sees black for every angle and frame.** Both RC4 and RC8 produce zero. The true box mean is 1/32. A normalized Gaussian preserves that mean. Residual blur, cubic reconstruction and a temporal average of these zeros still give zero. The error here is entirely at DC on the coarse grid, where the residual has gain 1.

I tested all 32 offsets on the M3 using the static native shader, whose radii differ slightly from the equations. The [4K test](stripes.csv) used the corrected S=32 coordinates and full reconstruction at σ=64. I discarded a 256-pixel border on each side to exclude image edges. Each FP32 reference mean was 7.96875 on a 0–255 scale. MPS, the box chain and dense HyperBlur returned 8 at every measured pixel for every alignment. The RC4 means ranged from 0 to 24.77 and RC8 from 0 to 20.28. **Both returned all black at offsets 0, 1, 30 and 31.** Their averages across all offsets are close to 8, so an evaluation that averages over alignments alone would hide the failure.

This disproves universal unbiasedness and guaranteed high-frequency placement of the error. It also explains why additional time samples cannot always repair thin geometry. The baseline deserves credit for identifying the blind spot in §3.4 and recommending a dense path in §6. Those sections contradict the stronger assertions in §1.1 and Proposition 2. The earlier Flutter test is an independent counterexample for a different stencil.

### Other deductions and numerical corrections

| Claim | Assessment |
|---|---|
| Variance conservation, equations 3–5 | Adding second moments is valid for normalized, centered convolution kernels with the stated model. The discrete box variance and continuous spline term are useful. Matching a second moment cannot guarantee a Gaussian transfer function. Decimation is phase dependent, the sparse kernel varies by cell, boundaries clamp and the EMA is nonlinear. Measure the actual impulse response by phase. |
| Radius limits and Tier 1 | The model's S=4 feasibility cutoff is 2.566 px. Calling all σ≤3.5 mathematically non-decimatable overstates that result. At σ=4 the proposed scale gives residual 0.767, violating the stated ≥1.07 target. At σ=128 and S=32 it is 3.948. The 3.5 cutoff is a tuning choice. At σ=16, S=8, four bilinear footprints nominally touch up to 16/64 = **25%** of texels, outside the abstract's 1.56–12.5% range. A footprint count also differs from unique pixels and memory transactions. |
| Proposition 1 | Opposite points cancel odd offset moments. Two orthogonal equal-radius pairs give covariance r²I/2 in the ideal interior. That proof is sound. It does not imply unbiased integration of an arbitrary image. The bilinear interpolant of arbitrary texels is generally only piecewise smooth, so the C⁴ Taylor argument needs its stated assumption. The 1/6 contribution is phase averaged. |
| RC8 symmetry and variance | A 45° rotation exchanges rings of **unequal** radii. The point set lacks eightfold rotational symmetry and the fourth-order angular terms generally leave a difference proportional to r₁⁴−r₂⁴. Using the baseline’s own radius laws, including 1/6, the variance deficit at S=32, σ=64 is **0.654% for RC4 and 1.028% for RC8**. The “<0.7%” bound fails for RC8. The [UV replay](uv.txt) also shows Dolomites RC4 47.15→47.05 dB, a 0.10 dB change beyond ±0.08. |
| “Blue noise” and spectral annihilation | The integral expresses a filtered error under model assumptions. It supplies no bound on this sampler's error spectrum. For the stated IGN function the two shifted inputs produce just two wrapped angle/radius seed differences in real arithmetic. A pleasing spatial pattern alone proves no blue-noise error spectrum. The benchmark's −169 dB at π is reproducible for the **ideal continuous** filter. The harness's normalized ±6 sampled residual gives roughly −67.92 dB there, or −77.47 dB after a cubic evaluation at a coarse knot. The latter illustrates just one reconstruction phase. See [calculations](check_math.py) and the [distinction between IGN and blue noise](https://blog.demofox.org/2022/01/01/interleaved-gradient-noise-a-different-kind-of-low-discrepancy-sequence/). |
| Proposition 3 | Rational independence supports asymptotic equidistribution of the ideal sequence. The cited three-distance result and the fact that one number is cubic do not establish the asserted bounded-approximation property or optimal finite-window discrepancy for that marginal. The CUDA implementation and iOS shader explicitly repeat phases after 1,024 frames. Test the actual 8–24 frame windows. |
| Effective samples and motion | For a linear infinite EMA at α=0.22 the effective weight count 8.09 and mean age 3.55 frames are correct. Converting this to 32.4 independent samples' variance reduction assumes uncorrelated errors of equal variance. Repeated textures, deterministic phases, clamping and adaptive α violate that model. The proposed Pe number is a sensible normalized displacement heuristic. The tested values 0.070, 0.083, 0.886 do not locate a universal threshold at 0.15. |
| Impulse prediction | The single-impulse calculation assumes independent uniform sample locations. Cross samples share a center, radius and rotation and exclude parts of the tile. The scene includes different impulse footprints and a background. The benchmark's own first comparison gives +4.19 measured versus +3.01 predicted, a **1.18 dB miss**. Only the temporal example is within 0.41 dB. Determinism eliminates sampling randomness while leaving possible approximation and alignment errors. |

