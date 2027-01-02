# Fold II • changing both grids in one blur pass

**Test.** Can a blur change both its input and output sampling rates continuously using just one separable filter in the transition, while preserving position, energy and Gaussian shape in motion?

**Result on one physical M1 iPad Pro.** Fold II had lower median GPU time than both Metal ports in all 40 matched cases. At native size with animated strength and content, it used 18% less GPU time than Smol Gaussian and 50% less than Dual Kawase. The strongest accuracy result was a much closer match to a Gaussian point moving through the sampling grid. The two best methods produced nearly identical mean errors on 8-bit photographs.  A broader evaluation and evidence that the specific transition improves perceptual quality are still needed.

[Interactive demo](../Demo.swift) · [Planner](Bridge.swift) · [Pass schedules](Rivals.swift) · [Metal](Rivals.metal) · [Raw measurements](results) · [Recompute the comparisons](report.py)

## 1. Device measurements

12.9-inch iPad Pro, fifth generation, M1 GPU, iPadOS 17.5.1. Xcode 16.4, Swift optimized whole-module build, Metal 3.0. The command buffers use compute shaders throughout. These are native **ports** of the isotropic algorithms in Aras Pranckevičius's [Blur Playground, revision 773d5f7](https://github.com/aras-p/blur-playground/tree/773d5f78ff50cde7c809ed900ad30ccd8e7afba7). No browser timing or author-supplied binary is involved.

### Varying strength every frame

[Motion log](results/motion.csv) · [Runner and CPU checks](Motion.swift). Two cosine cycles over σ12–80, a moving test scene, 24 warm-ups then 240 measured frames per method and resolution. Values are median / nearest-rank p95 milliseconds. The wall interval starts before preparing the filter and ends after waiting for GPU completion. Rendering the source, presentation and readback are outside both intervals. One-time setup, including Dual's calibration, is warmed.

| Resolution | Method | GPU ms | Serial wall ms |
|---|---|---:|---:|
| 2732 × 2048 | Fold II | 1.024 / 1.180 | 1.352 / 1.508 |
| | Original Fold | 1.019 / 1.180 | 1.350 / 1.504 |
| | Smol Gaussian | 1.249 / 1.684 | 1.581 / 2.004 |
| | Dual Kawase | 2.062 / 2.592 | 2.376 / 2.975 |
| 1920 × 1080 | Fold II | 0.511 / 0.567 | 0.796 / 0.891 |
| | Original Fold | 0.485 / 0.570 | 0.786 / 0.873 |
| | Smol Gaussian | 0.826 / 1.060 | 1.123 / 1.360 |
| | Dual Kawase | 1.293 / 1.312 | 1.586 / 1.638 |

At native size, median CPU plan preparation including the encode closure took 15.4 µs for Fold II, 25.5 µs for Fold I, 10.9 µs for Smol and 6.7 µs for Dual. Each method rebuilt its fields from fresh full-resolution data each time. Fold I remains highly competitive.

### Fixed strength, changing photographs

[Tokyo run](results/confirm.csv) · [Alps run](results/retake.csv) · [Schedule](Race.swift). Each entry is a pair of median GPU times in ms at 2732 × 2048, Tokyo / Alps. The two runs reverse the strength order, change the starting method, image and pan phase. Strength is in source pixels.

| σ | Fold II | Smol | Dual |
|--:|--:|--:|--:|
| 12 | 1.120 / 1.134 | 1.165 / 1.163 | 1.938 / 1.948 |
| 18 | 1.166 / 1.147 | 1.432 / 1.242 | 2.253 / 1.951 |
| 24 | 1.183 / 1.337 | 1.207 / 2.054 | 2.064 / 2.892 |
| 32 | 1.274 / 1.282 | 2.126 / 2.131 | 3.366 / 3.357 |
| 36 | 0.980 / 0.977 | 1.093 / 1.112 | 1.955 / 1.953 |
| 40 | 0.991 / 1.290 | 1.098 / 2.176 | 1.981 / 3.363 |
| 48 | 1.048 / 1.287 | 1.365 / 2.018 | 2.306 / 3.357 |
| 52 | 1.093 / 1.093 | 1.654 / 1.664 | 2.772 / 2.792 |
| 64 | 0.991 / 1.082 | 1.043 / 1.659 | 1.955 / 2.753 |
| 80 | 1.011 / 1.000 | 1.089 / 1.080 | 2.003 / 1.962 |

* Each of four methods runs once per pose, rotating the first method and reversing direction every four poses. There are 16 warm-ups and 80 recorded poses. Every method sees identical BGRA8 input, a complete BGRA8 output, private RGBA16F intermediates and clamped texture sampling. The four methods are Fold II, the unbalanced joint-transition control, Smol and Dual. Plans are cached for this test. The GPU interval includes downsampling through final expansion. No samples were discarded.
* All 40 row medians favored Fold II, including the 1080p cases. Fold II won 3,126/3,200 matched frames against Smol and 3,200/3,200 against Dual. Grouping consecutive poses into groups of ten gives 316/320 and 320/320 lower group medians. These repeated observations on one device are correlated.
* Median of the per-case fractional savings, calculated as one minus the ratio of lower medians, was 15.3% vs Smol and 50.0% vs Dual at native resolution, 35.9% and 61.1% at 1080p. The native advantage over Smol ranged from 2.0% to 40.7%. The raw durations show pronounced shifts within sessions. GPU clocks and competing activity were not controlled. No display FPS or energy claim follows.

## 2. Quality and motion

[Fold II results](results/confirm.csv) · [Reference methods](results/rival-audit.csv) · [Quality code](Audit.swift) · [Matched photos](results/matched.csv). All image errors below are in 0–255 units unless specified. The ideal filter is a normalized sampled Gaussian, using ±6σ for CPU profiles and ±5σ for the float GPU reference. Processing is in stored channel values. High-precision diagnostics use half-float outputs to expose errors below display quantization.

| Metric, lower is better | Fold II | Fold I | Smol | Dual |
|---|---:|---:|---:|---:|
| Mean absolute error of translated step | 0.0193 | 0.0283 | 0.0365 | 0.5086 |
| Peak edge error | 0.492 | 0.532 | 0.740 | 4.101 |
| Peak change in residual during σ sweep | 0.346 | 0.374 | 0.447 | 0.739 |
| RMS change in residual during σ sweep | 0.0299 | 0.0277 | **0.0249** | 0.0480 |
| Mean point kernel error, half L1 | **0.162%** | 0.288% | 3.903% | 6.932% |
| Worst absolute point energy error | 0.093% | 0.778% | **0.012%** | 0.077% |
| Worst centroid displacement, pixels | 0.038 | 0.028 | 10.607 | **0.016** |

* For each strength, a vertical edge moved through 128 integer positions on a 1024 × 128 texture. Average error includes the central 768 samples aligned to the edge. On the phase-averaged profile, 10–90% width divided by 2.563103 was within 0.14% of the target for all methods. The CPU calibration of Dual uses the horizontal dimension of each input. Matching a step width does not match the entire point response.
* The sweep used three stationary fractional edges and 273 settings at Δσ = 0.25. We subtract the exact reference at each setting before differencing adjacent residuals. Fold II improved the peak over Smol but had a higher RMS. Extra probes straddle transitions by 0.001.
* A 1024-unit isolated point visited 16 deterministic sub-grid positions per strength on a 1024-square half-float surface. We divide by the input energy and measure half the absolute sum of kernel differences **without** renormalizing the output. Smol's area reduction can place an isolated point at the center of a 16-pixel cell, giving up to 7.5 pixels per axis for these positions. Dual held position and total energy well, with a larger shape discrepancy. These are discrete sampled poses, not all possible phases or an HDR display test.

### The matched-photo result is much closer

[Sampled full-size reference](Matched.swift) computes direct horizontal convolution at 128 distributed columns and vertical convolution at all their rows. Each reference location uses dense support. The columns are offset by one quarter of a bin on Tokyo and three quarters on Alps. The first two measured poses from each timing run, all ten strengths and both resolutions are included. The temporal metric is the mean absolute change of the half-output error between poses at fixed pixels. Lower is better.

| Size | Method | BGRA8 MAE | Half MAE | Temporal MAE |
|---|---|---:|---:|---:|
| Native | Fold II | 0.25286 | 0.03931 | 0.04245 |
| | Fold I | 0.25390 | 0.04572 | 0.03916 |
| | Smol | 0.25409 | 0.04603 | 0.05106 |
| | Dual | 1.04481 | 1.00352 | 0.31179 |
| 1080p | Fold II | 0.25273 | 0.03764 | 0.03816 |
| | Fold I | 0.25378 | 0.04464 | 0.03479 |
| | Smol | 0.25563 | 0.05362 | 0.06062 |
| | Dual | 1.27500 | 1.23741 | 0.28338 |

At native resolution Fold II beat Smol in 18/40 individual BGRA8 comparisons and 9/20 temporal pairs, despite lower aggregate means. At 1080p those counts were 32/40 and 14/20. It beat Dual in all these comparisons. The native BGRA8 difference vs Smol is about 0.0012 codes, too small to infer a visible advantage. The all-pixel 769 × 513 checks add an odd-sized case for each photo and a synthetic scene. Dual clamps at each stage and does not preserve an extra original-edge ring, which can contribute large errors near the frame boundary.

## 3. The proposed mechanism

The method uses established spline subdivision, multirate filtering, tap pairing and moment fitting. The experiment combines the change of input and output grids into one finite impulse response **per output parity**, then switches to a factorization of the same operator. Its second design choice couples the subpixel positions of adjacent sampling pairs to conserve mass on a discrete sampler grid.

### Folding both grids

After the first two passes the grid step is eight pixels. In one dimension let R reduce by two with weights [1,4,6,4,1]/16 centered at even sites. Let S interpolate with [1,6,1]/8 at even output sites and the midpoint of adjacent coarse samples at odd sites. Let G be the residual Gaussian on the 16-pixel grid. B = S G R maps the fine grid to itself. With p = k mod 2, the row about k is

```text
B_p[d] = sum over m,j,l of S_p[m] G[j] R[l]  where d = 2(m+j) + l - p.
```

The CPU deposits those products directly into an offset table. With t = smoothstep(20,28,σ), the transition uses A = (1−t)F + tB, where F is a separately fitted fine-grid filter. Horizontal then vertical application computes A ⊗ A. This contains both mixed-direction terms. A crossfade of two complete 2D results would omit them. The endpoint t = 1 can be evaluated as R, two coarse axes, then S. The folded row and the factorized form agree by substitution and linearity. The transition incurs no second full-resolution blur. At σ28 the finer output refinement has also faded to linear interpolation, which can be removed without changing the ideal function.

**Interior moment argument.** For every parity, R and S reproduce constants and preserve the intended center. Both contribute one unit of variance in 8-pixel cells, including the odd synthesis midpoint. Given target residual variance v, choose variance v for F and (v−2)/4 for G. The factor four converts from coarse cells squared. Then B has variance 1 + 4 × (v−2)/4 + 1 = v. Because both rows have the same centroid and mass, any convex blend also has variance v. The derivative of smoothstep vanishes at both ends, so the ideal row and its first derivative agree across the switch for differentiable fitted filters. This argument covers the interior and exact arithmetic. It does not prove per-pixel Gaussian shape or bitwise continuity on hardware.

The planner uses v = (σ² − 14.7578125 − 10.75 − 8(1−t))/64. The debits are intake variance, mean linear expansion variance over output phases, and a narrow-strength refinement correction. The [CPU test](../checks/BridgeTests.swift) expands actual float packets at 6,801 strengths and 16 phases. Maximum absolute model errors were 4.52e−8 in mass, 2.88e−6 px in centroid and 2.01e−6 px in sigma derived from mean variance.

### What the ablations say

* **Hard switch.** At σ28 ± 1e−7 the worst one-dimensional row L1 change fell from 0.002079 to 1.19e−7 in the model. On the iPad a direct switch and the original joint transition both peaked around 0.127 codes at ±0.001. The analytic benefit did not establish a perceptual benefit at half precision. Fold II also changes the grid schedule relative to Fold I, so an improvement over Fold I cannot be attributed entirely to folding.
* **Sampler phases.** The four-read-per-axis tent uses pair masses in a 3:1 ratio. If the inner and outer fractional offsets are f and g, the two phase sums are proportional to 3(1−f)+g and 3f+(1−g). They agree when g=3f−1. Choose f=107/256 and g=65/256 so both are dyadic, instead of independently rounding 5/12 and 1/4. This slightly perturbs the ideal tent centroid for isolated input phases. The next restriction uses dyadic ±0.25 and ±1.25 offsets. These choices do not assume a documented Apple sampler bit depth.
* **Precision/speed tradeoff.** The initial joint version (bridge) had 0.515% peak energy error. A [25-lookup tent](results/ablate.csv) reached 0.044% but lost to Smol in some timings. The selected 16-lookup version (balanced) reached 0.093%. It retains one full-size bilinear expansion. [Initial timing](results/race1.csv) and [repeat](results/race2.csv) preserve the pre-selection runs.

## 4. Controls and limitations

* [Smol Gaussian source](https://github.com/aras-p/blur-playground/blob/773d5f78ff50cde7c809ed900ad30ccd8e7afba7/js/smol-gaussian.js). The port uses ceil halves per axis at working σ6, fused exact 4× reductions, fractional pixel-area integration, original-edge padding, variance subtraction, paired Gaussian taps tapered over 3–4σ and cubic B-spline expansion. The studied isotropic cases always magnify by more than two.
* [Continuous Dual Kawase source](https://github.com/aras-p/blur-playground/blob/773d5f78ff50cde7c809ed900ad30ccd8e7afba7/js/dual-kawase.js). Five down reads, eight up reads, floor sizes, shared down/up passes. The adjacent-level mix is fused into the first upsample and the last pass writes the destination directly. In place of a visual radius heuristic we invert the average analytical step response over 128 positions to obtain the blend. The original discrete endpoints are unchanged.
* All implementations use the same Metal queue, formats and texture boundary policy. The ports use float accumulation where needed and half storage. The reference project uses WebGPU render passes. A CPU check compared row-constant signals at four widths × ten strengths against direct area/point-sampled Gaussian/spline evaluation for Smol and separately reconstructed endpoints for Dual. The maximum discrepancies were 0.204 and 0.420 codes. This tests the axial operators and borders, with no assertion of bit identity to the WebGPU implementations.
* [Kraus, Quasi-Convolution Pyramidal Blurring (2009)](https://www.jvrb.org/jvrb/en/article/view/6.2009.6) already treats variation with position and continuously adjustable blur. [Unser et al.](https://bigwww.epfl.ch/publications/unser9305.pdf) give spline-pyramid foundations. The present evidence covers one iPad and two photographs, with parameters explored on that device. A submission needs independent hardware and images, a precision-matched study against a tuned same-target crossfade, and perceptual testing of moving highlights. The paired experiments are engineering evidence, not independent replications across devices.

## 5. Reproduce

From `benchmarks/fold`, use the signing variables described in the [parent guide](../README.md). Setting PRIOR=0 skips the optional older HyperBlurMetal package. Fold I and all three new algorithms are still built.

```sh
python3 study/report.py
mkdir -p build
swiftc -O Plan.swift study/Bridge.swift checks/BridgeTests.swift -o build/checkBridge
build/checkBridge
export PRIOR=0
./run.sh ipad confirm
./run.sh ipad retake
./run.sh ipad audit
./run.sh ipad motion
./run.sh ipad matched
./run.sh ipad demo
```

Use `mac` in place of `ipad` for local offscreen runs. To avoid rebuilding between iPad trials after the first installation, run `xcrun devicectl device process launch --device "$DEVICE" --terminate-existing --console org.hyperblur.FoldLab motion` with the desired mode. The other modes are `race`, `repeat`, `ablate` and the abbreviated `pilot`. The script stores the last device log for each mode under `build/ipad`. Pass one or more complete study logs to `python3 study/report.py` to verify and summarize them. Saved CSVs retain app records only.

The app's **Compare** view puts the selected reference on the left and Fold II on the right. Drag the dividing line. Switch between the two photos and Test. Pause and sweep independently. Compare includes two filters, so use the benchmark logs to compare isolated timings.
