# What remains when both blurs get the same correction?

**The large win survives a full-resolution sliding DCT. It disappears when the DCT gets the same reduced representation.** On one Apple M3 thread, substituting DCT-V for the small convolution inside HyperBlur changed paired median latency by less than 1%. Both benefited substantially from the same sparse correction. The matched comparison isolates the cost of correcting ambiguous output bytes.

[Reproduce or render an image](PROTOCOL.md) · [Full tables and scene timings](results/summary.txt) · [Raw CSVs](results/) · [Verification](results/verification.txt) · [Prototype detector](profile.h) · [Prior study](../authors/README.md)

## The decisive comparison

Each visit blurs a complete opaque 3840 × 2160 RGBA8 image to a new full-size result at σ64. Twelve native crops, six new here. The target is the normalized discrete Gaussian through ±5σ inclusive, replicated boundaries and one round to nearest with halves up. Each row below matched all 298,598,400 RGB bytes and opaque alpha on these photos. No rerenders here. Times in ms are medians of per-photo medians. A and B used different shuffles in fresh processes. Each includes setup, intermediate buffers, both axes, correction, packing and teardown.

| Predictor and final check | A | B |
|---|---:|---:|
| Previous detector, HyperBlur with strips | 24.65 | 24.86 |
| **New detector, HyperBlur with strips** | **28.19** | **28.43** |
| Same detector and predictor, direct source dots | 44.08 | 44.57 |
| Sliding DCT-V on the HyperBlur grid with strips | 28.48 | 28.47 |
| Same grid DCT, direct source dots | 44.37 | 45.13 |
| Full-resolution FP64 sliding DCT-V order 7 with strips | 125.15 | 125.89 |
| Full-resolution FP64 sliding DCT-V order 8 with strips, follow-up | 132.82 | 133.77 |
| HyperBlur with strips, paired with order 8 | 28.39 | 28.38 |

The last two rows use their own paired sessions. Order 7 missed one byte on Berkeley image train323016. Order 8 passed that broader test. These are [local optimized implementations](dct.h) of the published recurrence. The [reduced variant](grid.h) is a deliberate hybrid. It gets the stride-16 grid, reconstruction, packed output, retained data and correction. Its dense coefficients come from the target frequency samples divided by the analysis response. This swap is the most important negative result. It isolates which part of the pipeline is interchangeable.

![Per-photo latency with strips and full source checks](results/paired.svg)

### What the faster check buys

A dot evaluates the full clamped FP64 Gaussian at a disputed output using symmetry, NEON and folded tails. A strip query reuses a lossless stride-four projection. It adds the small residual near the two moving cutoffs on each axis using four narrow bands of original pixels. The closest cases still get a source dot. [Derivation and last-stage bound](../published/METHOD.md) · [Strip implementation](../published/strip.h) · [Direct control](../challenge/correction.h)

* In both launches the HyperBlur pairs agreed on the first 46,992, second 8,439 and third 4,593 escalations. The last step used **7 full source dots instead of 2,627**. The median paired ratio was **1.53× and 1.55×**. All 24 scene pairs favored strips. Even the smallest ratio was 1.40×. With the reduced DCT the ratios were **1.56× and 1.57×**, again all 24 pairs.
* A direct competitor can narrow the last margin on unflagged content from 1.5 to 0.5 millionths of a code. With this change on both sides, HyperBlur took 27.02 / 27.51 ms with strips vs 41.41 / 41.27 with dots. Both had zero errors in the audited whole images. The paired ratio held at 1.50× in both launches. Omitting the final check entirely lost eight bytes on the six original photos. The less conservative setting is exploratory.
* The three last photos, station, road and stream, were first scored after the detector choice. HyperBlur took 27.47 / 27.35 ms and the reduced DCT 27.51 / 27.34 ms. The source-dot control took 41.88 / 42.46 ms on HyperBlur. The observed advantage depends on support size. On three 1080p crops at σ32 the paired dot-to-strip ratio was just 1.05× / 1.04×. At σ96 it was 1.24× / 1.22×.
* The detector costs time. Against the previous version, median 4K latency rose about 14%. Pooled p95 grew from 29.02 / 29.56 to 36.34 / 36.98 ms. Individual outliers remain in the data, including one 111.71 ms visit with the narrower margin. A single-thread 60 Hz claim would be unjustified.

## The original implementations

I intercepted output before rounding in [Fukushima Lab SlidingConv](https://github.com/fukushimalab/SlidingConv/tree/4fed0db437d4dcfe1f704ecc1d9d99286ce0a230) and before dithering in [libass 0.17.4](https://github.com/libass/libass/blob/0.17.4/libass/ass_blur.c). These runs used the **original Studio correction**, before changing the detector. Same repair code, same six original 4K inputs, real upstream execution on every visit. Halide kept its compiled plan and buffers. The prior stock unroll did not scale to this frame size, so I used the earlier loop schedule. The normalization, halo and schedule details matter. [Wrappers](predictors.py) · [Native results](results/sc9.csv) · [NEON results](results/ass.csv)

| Predictor | Differing bytes before repair | Same correction, ms | Remaining differences | Wider oracle gate with cap, ms | Wider gate without first cap, ms |
|---|---:|---:|---:|---:|---:|
| SlidingConv FP32 order 9 | 247,378 | 465.54 | 235,477 | 839.69 | 801.80 |
| libass NEON, Q14 before dither | 2,291,893 | 39.18 | 2,273,300 | 411.52 | 1,895.58 |

Both oracle columns reached zero. With the normal cap every frame reran through the FFT. Lifting only the first cap let every frame complete through sparse repair. The oracle gets to see each reference when choosing the narrowest symmetric gate that covers all raw errors, plus a small numerical cushion. It needs at least 9.2–23.7× the first budget for SlidingConv and 76.0–154.8× for libass. This [coverage calculation](results/coverage.csv) applies to a single distance-to-half width per frame. A better classifier or dense repair could change this. The oracle figures are diagnostic and unsuitable as headline speed ratios.

## Breaking and repairing the detector

A line with holes at the three transverse probes fooled the previous detector at **10 of 180** targeted outputs. The full source-dot variant and full-resolution order 7 failed at the same ten locations. The expensive check never saw those errors. Adding eleven Gaussian quantiles passed those probes and then failed **13 of 180** when the holes moved to cover the new positions. [Generator](gaps.py) · [Three-probe results](results/three.csv) · [Quantile counterexamples](results/holes.csv)

The new [profile test](profile.h) keeps the previous detector. For a borderline point still considered ordinary, it averages a continuous run of the already retained stride-four samples over about ±σ transverse to each moving endpoint. Each sample covers 19 overlapping source positions. Seven neighboring averages yield five signed second differences. A magnitude of 12 codes triggers the existing wider checks. This reads a small piece of the retained image only for disputed points. It is an empirical detector. Cancellation, sub-grid patterns and earlier gates are open failure modes.

* Across **1,110 distinct targeted probes**, including 750 from further seeds, the previous detector missed 54. HyperBlur and the full-resolution order-8 comparison with the new detector missed zero. All 54 failing images were then checked in full. The previous detector had exactly 54 wrong bytes on them, the new one zero. The other generated images were checked at the nominated point only. The original ten historical images also passed in full. [Whole-image audit](results/audit.csv)
* Combining the twelve 4K photos, six HD crops, ten historical images, 54 new failure images, 300 Berkeley cases and four prior HD crops gives **386 whole-image comparisons, 594,790,404 RGB values**. HyperBlur and full-resolution order 8 matched the independent reference throughout. The reduced DCT was restricted to σ64. It matched the twelve 4K crops, 300 Berkeley cases and nine failure images in its σ64 audit. The photos and constructed families include development data.
* Separately, on two opaque 1080p near-tie patterns the workload cap forced an FFT, taking 108–110 ms for the new version vs about 102 ms for the FFT alone. The two FP64 FFTs disagreed on **2,274,867 bytes** across these two images. No error exceeded 0.500000001 code. Noise and border controls matched. These [tails](results/tail.csv) rule out blanket byte-equality and worst-case speed claims.

