# Which part of the CPU filter saves time?

On Apple M3, substituting standard interpolation or running an independently implemented grid filter produced similar timing and quality. The following controls isolate filtering, input reduction and interpolation.

[Recomputed report](results/report.txt) · [Raw measurements](results/) · [Exact identities](algebra.py) · [Matched substitutions](control.cpp) · [Separate implementation](direct.cpp) · [Motion trial](../motion4k/README.md)

## What the controls vary

1. **Change the interpolation step.** The visual comparison used the CPU path with 4 × 4 input averaging, stride-16 filtering and six-point Lagrange interpolation. I replaced the interpolation with ordinary four-tap cubic B-spline synthesis and adjusted the residual Gaussian variance. I also tested replacing both the reduction and interpolation filters with the nominal binomial weights from libass. All three used the same packed input and output, scheduling, precision, border rule and coarse Gaussian code. The speeds were close and the first substitute matched all three peak pan scores. A special speed advantage from the original choice of subfilters is unsupported.
2. **Remove the shared implementation.** A separate NEON program uses no HyperBlur source, headers or calls. It splits each input strip among adjacent grid points using triangular weights, filters the grid with a small Gaussian, reconstructs with cubic B-splines and expands linearly. It uses its own scheduler, stencil loops, strip projection and vectorized writer. The fast version gives each 4 × 4 group one position. Its pixel-wise version weights each pixel by its own position. Both read every pixel. This is a locally written control using familiar mathematics, informed by the earlier experiment. It retains the 16 and 8 pixel spacings. It is neither an independent discovery nor an upstream library benchmark.
3. **Test a structural claim.** The complete interior, real-linear operator collapses to one prefilter and one interpolation FIR around a coarse-grid Gaussian per axis. The algebra below identifies a direct representation in an existing design family. The exact packing, boundary implementation and quantization are outside that identity.

## Measurements

Apple M3 CPU. Median milliseconds per fresh opaque 3840 × 2160 RGBA8 frame at σ64. Up to four Grand Central Dispatch tasks. Each pair of columns comes from two launches. Compare only within a series. The earlier high-level libass comparison had a different pipeline, wrappers and machine load.

| Series | Method | Run A | Run B | Paired time ratio to corresponding HyperBlur |
|---|---|---:|---:|---:|
| Substitution | Judged HyperBlur | 1.364 | 1.379 | 1 |
| Substitution | Cubic B-spline | 1.408 | 1.336 | 0.988 |
| Substitution | libass weights in same pipeline | 1.404 | 1.396 | 1.015 |
| Substitution | HyperBlur Smooth | 1.481 | 1.478 | 1 |
| Substitution | Smooth with cubic B-spline | 1.468 | 1.453 | 0.976 |
| Substitution | Smooth with libass weights | 1.497 | 1.494 | 1.011 |
| Separate code | Judged HyperBlur | 1.352 | 1.409 | 1 |
| Separate code | Grouped triangular projection | 1.404 | 1.527 | 1.075 |
| Separate code | HyperBlur Smooth | 1.478 | 1.515 | 1 |
| Separate code | Per-pixel triangular projection | 1.437 | 1.478 | 0.968 |

The last column is the geometric mean of the control median divided by the corresponding HyperBlur median in each photo and launch. Values over one favor HyperBlur. The grouped control took 7.5% more time at 4K, about 2.2% more at 1080p σ32. Individual 4K photo-run ratios ranged from 0.899 to 1.319. HyperBlur retained an advantage in p95 latency over the separately written controls in these 4K runs. The independent pixel-wise code was faster at the median than Smooth and showed larger motion deviations on some stress cases. The one-task 4K cubic comparison was 3.241 / 3.242 ms versus 3.253 / 3.247 ms for the original. [Full tables including tails, one-task controls and 1080p](results/report.txt).

The previous approximately sixfold win refers specifically to the [complete libass 0.17.4 NEON bitmap pipeline with a local optimized RGB adapter](../motion4k/README.md). It remains a measured comparison against that implementation. There is no general sixfold advantage over optimized multirate filtering. The binomial control here uses published weights in floating point on a different grid. It does not reproduce the original library's integer rounding, dither, number of pyramid levels or transparent exterior.

## Measured quality

All eight methods differed by at most one RGB level from the independent FP64 clamped Gaussian on six 4K photos at σ32, 64 and 96. All measured 63.985 pixels for the σ64 blur width across 32 edge alignments. Synthetic stress inputs do exceed one level. The original viewer rated the judged version equal to Gaussian on three native-scale windows. No human rating transfers to the controls.

| Method | Mean RGB RMS, σ64 | Peak pan error change on Library / Fine lines / London | Peak on changing width | Peak stripe change, σ64 |
|---|---:|---:|---:|---:|
| Judged HyperBlur | 0.07553 | 0.190 / 0.625 / 0.102 | 0.503 | 2.375 |
| Cubic B-spline | 0.07557 | 0.190 / 0.625 / 0.102 | 0.468 | 2.375 |
| libass weights | 0.07570 | 0.179 / 0.625 / 0.102 | 0.494 | 2.375 |
| Separate grouped | 0.07609 | 0.212 / 0.625 / 0.099 | 0.582 | 2.500 |
| HyperBlur Smooth | 0.07728 | 0.101 / 0.101 / 0.067 | 0.369 | 0.125 |
| Smooth with cubic | 0.07731 | 0.101 / 0.101 / 0.067 | 0.369 | 0.125 |
| Smooth with libass weights | 0.07768 | 0.101 / 0.101 / 0.067 | 0.380 | 0.125 |
| Separate per-pixel | 0.07593 | 0.101 / 0.134 / 0.059 | 0.425 | 0.250 |

Motion scores measure the change in signed luminance error on a tracked 8 × 8 patch, in 8-bit levels. A smaller number indicates less variation relative to the reference. These are diagnostics, with no assumed threshold of human visibility. The 64-frame pans use exactly the previous 4K render and crop geometry. The stationary width test covers 41 integer sigmas from 24 to 64 on two crops. The gratings cover periods 2, 4, 8 and 16, phase reversals and nearby frequencies on both axes. The tests use the [parent references and stress protocol](../motion4k/stress.py) and [pan evaluator](pans.py).

## Algebra and prior work

Write B for the normalized four-sample box and * for convolution. Start with a box average at step four. The ten weights in the second stage are exactly B * B * B. Since 1 + z + z² + z³ factors as (1 + z)(1 + z²), this second stage is also exactly two consecutive factor-two reductions with the normalized four-tap binomial [1,3,3,1]. The full prefilter has 40 taps after inserting three zeros between neighboring taps in the second stage and convolving with the initial box.

For synthesis, the two quarter phases come from ordinary Lagrange interpolation on six adjacent coarse samples. Express them as one 12-tap filter on a zero-inserted sequence. Combining it with the last step-eight linear expansion yields 104 taps. The analogous cubic construction takes 72 taps. [Exact rational checks](results/identity.txt) verify the reduction factorization, interpolation phases, normalization and reproduction of linear ramps. The two-dimensional interior operator is separable. These identities cover the unquantized target, before float accumulation and Q7 packing, away from the boundary.

* [Ma, Adams and Ragan-Kelley, Finding Fast Filters, §§3.1, 3.4, 3.6 and 4.6](https://arxiv.org/html/2607.20634v1) describe a prefilter, subsampling, an inner operator, zero insertion and interpolation with freely parameterized FIRs. This structure can express the collapsed interior construction. Their implementation guide also discusses CPU scheduling and circular buffers. This observation does not say their search evaluated these particular tap counts or chose these weights. Their published performance experiment uses different hardware and single-channel inputs. I found no public runnable optimized artifact for this specific test in the sources searched, so there is no head-to-head measurement against their best implementation.
* [libass reduction and expansion](https://github.com/libass/libass/blob/0.17.4/libass/c/blur_template.h) and [its blur design](https://github.com/libass/libass/blob/0.17.4/libass/ass_blur.c) motivate the alternate inner pair. Two fifth-order binomial reductions collapse to the fifth power of B. The two expansion phases use [5,10,1] and its reverse divided by 16.
* [ImageJ GaussianBlur](https://imagej.net/ij/developer/source/ij/plugin/filter/GaussianBlur.java.html) uses reduced filtering with variance adjustment. [Unser on splines](https://bigwww.epfl.ch/publications/unser9902.pdf) covers the underlying basis. The cubic control uses raw samples as spline coefficients with variance compensation, without exact cardinal spline prefiltering. [Halide's scheduling tutorial](https://halide-lang.org/docs/tutorial/lesson_08_scheduling_2.html) illustrates removing large intermediates with local storage and circular buffers.

## Adversarial check

For a one-pixel horizontal pan, form the two aligned, linear, interior filters of a tracked patch. Their difference D sums to zero. The largest possible absolute change over samples in [0,255] is 127.5 times the sum of absolute coefficients of D, attained by a binary input supported on the positive coefficients. Horizontal and vertical factors separate under horizontal translation. [witness.py](witness.py) enumerates all 16 phases in each direction, computes that value numerically, constructs the masks and runs every renderer on each mask. The numeric estimate applies to real-linear filtering and a horizontal pan. It is not a certified bound on rounded output, arbitrary trajectories or edges.

At σ64 the modeled worst 8 × 8 changes are 2.38374 for the judged output, 2.38369 for cubic and 2.38367 for the binomial control. All three reach 2.375 on the actual byte witnesses. With triangular input weighting the modeled values drop to 0.01938, 0.01938 and 0.01655. The separate pixel-wise triangular projector reaches 0.10981 in the model. This explains why a marginal timing lead on photographs does not settle motion quality. [All transfers](results/all_witness.csv) · [3,840 output checks](results/model_check.txt).

## Reproduction and limitations

The [timing driver](trial.py) makes fresh one-shot calls including allocation, setup, worker dispatch, boundary handling and all writes to a distinct full-size buffer. Source generation, file decoding, SHA-256 output checks and display are outside the clock. Two warmups per scene, seeded method shuffles for each shifted input, 12 timed calls per photo in the substitution series and 10 in the independent series. Each launch covers both sizes and six unscaled photo crops. These six photos are separate from the pilot set and have appeared in earlier work. Only this session's within-run comparisons are appropriate. Earlier runs had different absolute timings. No hardware isolation or energy measurements. The report enumerates all 6⁶ photo resamples, keeping each photo's two launches together. The percentile intervals describe sensitivity to photo selection on one computer.

Logs use 0 and 100 for HyperBlur and Smooth, 32 and 132 for their cubic substitutions, 54 and 154 for the binomial substitutions, 200 and 201 for the new separate implementations. For the [pilot](results/pilot.csv), the tens digit gives the reduction kernel and the units digit gives the synthesis. Mode 35 duplicates 0 through the alternative implementation and must reproduce its bytes. The original sibling build and the updated comparison matched on [40 checks](results/check.txt). [ASan and UBSan](results/sanitizers.txt) checked both task counts and constant colors. The scalar model was tested against binary gratings and edges, including fractional sigma. All checks are finite evidence.

On Apple Silicon with Xcode, Python 3.14, NumPy, SciPy and Pillow, start here. To replay the full study, use the existing absolute scratch paths from [the parent study](../motion4k/README.md), including both gallery batches. Supply a new output directory. The replay compiles the consolidated sources. Archived runs were collected in stages, so expect different timings.

```bash
shasum -a 256 -c manifest.sha256
python3 algebra.py | diff - results/identity.txt
python3 report.py | diff - results/report.txt
bash replay.sh AUTHORS PUBLISHED SHARED NEW
```

