# HyperBlur Studio and the Gaussian rounding challenge

**The new CPU prototype fixed all ten saved failures and kept the median speed advantage on this M3.** A full scan of the ten images found 35 wrong bytes in the previous version and zero in the new one. At 4K, σ64, the new version took **25.14 and 25.57 ms**, compared with 26.32 and 26.51 for the old one. Library and skyline got slower. Exact rounding for arbitrary inputs remains unverified.

[Run the app](../../../../apps/blur_studio/README.md) · [Results by method and scene](results/summary.txt) · [Full quality audit](results/quality.csv) · [Protocol and sources](PROTOCOL.md) · [Previous study](../published/README.md)

### See a real failure

In Studio, click **Rounding**, then **Earlier**. At σ64 the yellow marks show the previous algorithm's one-code errors on a concentric pattern. Some overlap. Switch to **Accurate** and all 18 disappear. This is the original [σ64 coarse witness](../published/results/witness.csv), saved as a [lossless image](rounding.png). The visualization compares against a double-precision vDSP FFT. The benchmark also checks a separate SciPy implementation. Studio's other modes have different accuracy targets.

### What changed

1. The existing multiresolution predictor retains a lossless integer representation of the first filtered grid. Sparse checks originally read one channel with a stride of four. The new version splits the retained grids once per call and uses contiguous NEON loads, exact widening and the same FP64 sum trees. This adds about 11 MiB at 4K and σ64. The [layout-only control](planar.h), mode 32, reduced the median to about 23 ms. This buys time for stronger checks.
2. The error is most dangerous near a half-integer when the image has structure aligned with the sampling lattice or the two ends of the truncated Gaussian. Use the stride-four grid to score axis-aligned oscillation per channel around the output and four locations at ±5σ. Average across the other axis before taking absolute second differences. Compare to both an absolute threshold and the local standard deviation. Increase the precision margins in suspicious regions. [Profiles](coherent.h) · [Contrast normalization](normalized.py) · [Escalation](planar.py)
3. A thin line near an endpoint can disappear in those averages. At the intermediate precision check, a borderline output triggers a small source test across the 19-sample support of each endpoint residual. A coherent second difference widens two remaining checks. This test only runs on a subset of queries. [Source test](thin.h) · [Integration](edge.py)
4. Use the [previous strip correction](../published/METHOD.md) near the last rounding boundary. Check the original source directly for the closest cases. If the correction work becomes dense, abandon sparse repair and recompute the entire image with the FP64 FFT. The [early stop](boost.py) restores the checkerboard tail after simply increasing the budget nearly doubled it.

### One-shot timing

One unpinned Apple M3 CPU thread. Six native 3840 × 2160 photographs, opaque RGBA8 to RGBA8. Include plan construction, memory layout changes, corrections, output and teardown. Compare normalized radius 5σ inclusive, clamped boundaries and a single final rounding step. Entries are medians of six per-photo medians from two independent processes. [Launch A](results/last_642317.csv) · [Launch B](results/last_171431.csv)

| Version | A / B, ms | RGB bytes different from the independent Gaussian |
|---|---:|---:|
| Previous lsStrip with fallback | 26.32 / 26.51 | 0 |
| Oscillation checks, 47 | 24.88 / 24.93 | 0 |
| **Accurate in Studio, 55** | **25.14 / 25.57** | **0** |
| Same checks, direct source dots, 57 | 36.03 / 35.69 | 0 |
| Accelerate vDSP double FFT | 361.76 / 363.08 | 0 |

The strongest attribution test is **55 vs 57**. Both sent the same 23,401 channel values to the first check, 4,411 to the next and 1,932 to the stride-four check. The direct version evaluated 652 full source dots. The strip version needed four. The paired median speed ratio was 1.441× / 1.412×, with a minimum of 1.351× over twelve scene pairs. This isolates the benefit of localizing the residual under the same screening rules. It does not attribute the entire FFT gap to that step.

Four scenes improved vs the previous path. Skyline went from 25.35 to 28.71 ms and 25.68 to 29.24 ms. Library went from 25.51 to 27.54 and 25.60 to 27.66. Pooled p95 for the new implementation was 28.71 / 29.35 ms, with a worst visit of 32.91 ms. The ten adversarial inputs vary in size. Their median rose from 3.51 / 3.63 to 5.67 / 5.87 ms. **The repair has a cost.** No full-frame fallback occurred on those ten or on the photos.

### How the tests tried to break it

- **Originals.** Exactly the ten input hashes from the previous study. All ten selected red values were previously wrong. The full-frame comparison covers 41,382,912 RGB values. [Paired timings](results/allten_642317.csv) · [Repeat](results/allten_171431.csv)
- **Previously scored photographs.** All 310 cases matched, covering 313,143,300 RGB values. This includes the six 4K photos, two widths on two HD crops and 300 Berkeley images. All were available before the final iteration. [Regression](results/regression55.csv)
- **450 further constructed images.** Change phase, axes, inversion, contrast, width and approach distance to a half. All 639,026,176 red values matched, with constant green, blue and alpha explicitly checked. Six cases used the fallback. This set combines development cases and later challenges. These images share a construction. [Whole frames](results/full55.csv) · [Generator](variants.py)
- **Independent stroke family.** Place one line around the ±5σ endpoint, vary its width from one to four, and adjust a central patch to put a specified response near a rounding boundary. This generator never reads the fitted filters. Mode 47 failed [4/100](results/cutoff.csv). A two-pixel jump detector fixed them and then missed [1/160](results/blind.csv). Checking the whole residual band corrected both sets. On [200 new strokes](results/finalstrokes.csv) generated after fixing that rule, the old path missed four and mode 55 missed zero. **Only the nominated value was scored on each of these 460 images.** Direct clamped FP64 sums and vDSP agreed on the nominated bytes. None of the 460 tests used the fallback in mode 55. [Generator](cutoff.py)
- **Near ties.** Two 1080p checkerboards saturated the workload and cost about 107–108 ms including the FFT rerender, vs 101–102 ms for the FFT. Across them vDSP and SciPy disagreed on 2,274,867 bytes close to half, with zero errors exceeding 0.500000001. This is real disagreement under byte equality. Noise and the border fixture agreed in RGB. [Tails A](results/fallback_642317.csv) · [Tails B](results/fallback_171431.csv)

### What the authors' code establishes

We ran unmodified [Fukushima Lab SlidingConv](https://fukushimalab.github.io/SlidingConv/), [libass's NEON cascade](https://github.com/libass/libass/blob/0.17.4/libass/ass_blur.c), [Getreuer's IPOL code](https://www.ipol.im/pub/art/2013/87/) and [OpenCV](https://github.com/opencv/opencv/tree/4.10.0/modules/imgproc/src). The [protocol](PROTOCOL.md) gives the wrappers, actual schedule changes, formats, accuracy and costs. OpenCV's FP64 two-filter path matched the six 4K outputs at 1,168 ms. libass with native boundaries was faster at about 21 ms but changed 19.27 million interior bytes alone. The 4K author DCT schedules also missed the target. A matched-quality speed ratio against these approximations would be misleading.

Multirate convolution, smooth downsampling, least-squares reconstruction and adaptive precision are established techniques. This experiment **uses the moving support of the truncation residual twice**, first to detect risky rounding decisions, then to repair selected pixels from the retained integer projection and four source strips. The direct-dot control and stroke challenge give two separate reasons to investigate that choice. The experiments do not establish universal correct rounding. The bound in the earlier study applies to the final estimator only. The next decisive test would give the closest optimized multirate competitor the same edge convention and compare both approaches with and without this repair on new native images and CPUs, with independent adversaries that vary along the strips between sampled rows.
