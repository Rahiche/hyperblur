# Does a better Precise erase the Gaussian speedup?

**It erases the old lead. The new implementation still wins on these 4K photos.** On one Apple M3 CPU thread at σ64, a tuned Precise-derived control took 17.86 and 17.91 ms including setup. The previous DEEP guard took 18.18 and 18.35 ms. The new `rim` path took **14.26 and 14.32 ms**, about 20% less time than the tuned control at similar aggregate error. The more accurate `tier3` path took **15.82 and 15.83 ms**. Both read a fresh full input and write a full output. No production changes.

The cleanest evidence for the new part comes from a second comparison. For every ambiguous channel, the expensive control uses the finer of two existing reduced images. **Checking first on the coarser image and escalating only 9.75% of these decisions saved about 2.2 ms per frame.** The two paths produced identical bytes on all 204 photos at σ64. They differed on synthetic patterns. This is a measured result on one machine and a candidate for further research.

[Full tables](results/summary.txt) · [Main trials A](results/native_183373.csv.gz) · [B](results/native_66239.csv.gz) · [Quality](results/quality_native.csv) · [Opt-in renderer](render.py) · [Prior study](../README.md)

## Four 3840×2160 native crops, σ64

Each time is the median of four photo medians, in milliseconds, from separate process launches A and B. The two scopes use independent timings. One-shot includes plan creation, workspace allocation, application and destruction. Reuse keeps the plan and workspace but recomputes every image. Misses count RGB errors above 0.500000001 code against the real-valued reference, summed once over **99,532,800** values. Peak is the largest absolute error in codes.

| Method | One-shot A / B | Reuse A / B | Misses | Peak |
|---|---:|---:|---:|---:|
| Precise | 50.560 / 50.180 | 50.141 / 50.000 | 1,194 | 0.500064084 |
| Earlier optimized Precise, `thin` | 25.042 / 25.420 | 24.042 / 24.622 | 1,194 | 0.500064084 |
| Previous DEEP `guard` | 18.180 / 18.345 | 16.791 / 16.913 | 124 | 0.500015779 |
| Precise-derived, narrow check `balRim` | 16.682 / 16.621 | 16.126 / 16.172 | 171 | 0.500033815 |
| Precise-derived, wider check `balanced3` | 17.861 / 17.914 | 17.435 / 17.506 | 82 | 0.500023210 |
| Precise-derived, two checks `progRim` | 20.621 / 20.467 | 20.083 / 19.961 | 77 | 0.500023210 |
| Stride 16 check alone `centerRim` | 13.783 / 13.781 | 13.152 / 13.204 | 119 | 0.500012850 |
| **Adaptive `rim`** | **14.256 / 14.318** | **13.546 / 13.521** | **74** | **0.500012850** |
| **Adaptive `tier3`** | **15.815 / 15.834** | **14.970 / 15.046** | **48** | **0.500003656** |
| Default HyperBlur | 2.626 / 2.638 | 2.568 / 2.552 | 3,574,866 | 1.118130109 |

All rows above except default have median 58.9212081 dB to the displayed precision and zero perimeter misses. Both adaptive paths met the project's strict four-metric comparison against Precise on 4/4 photos. The paired one-shot speed ratios for `balanced3 / rim` were 1.255× and 1.251×, with every photo above 1.22×. These are comparable errors in aggregate. On the four individual photos `rim` passed all four metrics against `balanced3` on just 1/4, and `tier3` on 3/4. The alpine crop favors `balanced3` by 0.00000012 code in peak against `tier3`. Of 88 byte disagreements with `balanced3`, `rim` was closer 48 times and farther 40 times. Four photos give little evidence for a population difference that small. Default remains much faster at lower fidelity.

## Isolating the work

- **Improve the opponent.** Start with Precise's signed transpose projection and Gaussian-adjusted eight-knot interpolation. Give it the same packed detector and FP64 point queries. Recontracting only the final 8×8 knots still left 1,003 misses (`knotFast`). Keeping one projected axis and querying the source-width Gaussian on the other took 27.84 / 27.76 ms and left 210 misses (`yRim`). The stronger `balanced3` projects both axes, exploits phase symmetry in the input pass, shortens accumulation chains, and fits shifted 43-tap filters to that actual signed projection by least squares. It uses the same paired output, wider detector and sparse source-edge correction as `tier3`. `progRim` goes back to the retained first projection for the hardest queries. It recovered five further decisions at a cost of about 2.6 ms. Unblocked projection (`symRim3`) got 120 misses in the additional run. [Controls](correction.h) · [Full development sweep](results/quality_controls.csv)
- **Reduce input work.** The adaptive paths retain the [parent study's](../METHODS.md) six-box analysis, NEON integer stride-four reduction, binomial cascade through strides eight and sixteen and phase-specific fits to the actual discrete Gaussian. A separate [instrumented run](results/stages.csv.gz) measured input through blurred knots at 5.51 ms for `tier3` vs 8.72 for `balanced3`. Horizontal expansion took 0.39 vs 0.34 ms and vertical expansion, packing and checks took 9.12 vs 8.39 ms. These reused-plan stage medians locate the advantage in the input computation. They need not sum to a particular wall-clock observation.
- **Share output arithmetic.** At σ64 the two phases k and 16−k reverse the eight interpolation weights. [pairs.h](pairs.h) shares four sums and differences of opposing knots, centers even terms on the middle pair to preserve constants and produces both phases by a final sum and difference. Phase zero copies a knot and phase eight uses the even part alone. Both axes specialize this case. With the same adaptive checks and conventional expansion, `single` took 17.13 / 17.06 ms for 79 misses. The arithmetic order changes some bytes. Other strengths retain the general synthesis.
- **Spend precision on individual outputs.** The original FP32 bias of 384.5 on predictions centered at 128 makes a provisional byte and a proximity test available in the same NEON word. The block slow path locates channels within 1/65536 of a half-code for `rim`, or 3/65536 for `tier3`. Recompute that output phase directly from the stride-16 analysis image in FP64, bypassing knot interpolation. Within 0.000002 or 0.000004 of a half-code respectively, query the existing stride-eight image with its own fitted phase weights. No second dense blur. For flagged outermost channels still within 0.000015, use a source-space FP64 Gaussian dot. This replaces the old separate perimeter sweep. The first, second and edge budgets are floor(WH/1024)+80, floor(WH/32768)+8 and 8 per frame. These are heuristic thresholds and work caps. At σ32 and σ48 the two grids have strides eight and four. At σ16 there is only stride four. [Implementation patch](changes.patch)

## A matched-output control

The follow-up [fixed-query binary](fixed.patch) holds reduction, packing, triggers and synthesis constant. It can use stride eight for **every** flagged value, skipping the stride-16 query. Same four images, two further randomized process launches. [C](results/fixed_37013.csv.gz) · [D](results/fixed_55464.csv.gz) · [Scores](results/quality_fixed.csv) · [Byte comparisons](results/compare.csv)

| Check policy | One-shot C / D, ms | 4K misses | 4K stride-eight queries |
|---|---:|---:|---:|
| Wide, stride 16 only `center3` | 15.073 / 15.071 | 97 | 0 |
| Wide, always stride 8 `fine3` | 18.154 / 18.143 | 48 | 8,638 |
| Wide, adaptive `tier3` | 15.953 / 15.884 | 48 | 842 |
| Narrow, always stride 8 `fine` | 15.213 / 15.168 | 71 | 3,622 |
| Narrow, adaptive `rim` | 14.354 / 14.287 | 74 | 394 |

The wide adaptive check matched the full RGBA arrays of `fine3` on 4/4 native crops and 200/200 Berkeley photos. Vertical expansion with checks fell from 11.38 to 9.12 ms. The narrower adaptive check differed from `fine` in five RGB bytes on the native images and seven on Berkeley. The wide adaptive path differed from `fine3` on noise and both near-half patterns. Equality on the photos is empirical. The main controls were rerun in this binary and matched the earlier output hashes.

## Limits and verification

- **Tails matter.** On the native photos `rim` one-shot p95 was 14.77 / 14.73 / 14.62 / 14.63 ms in A–D. All 112 visits were under 1000/60 ms, worst 15.92 ms. `tier3` met that budget on 110/112. Its p95 values were 16.24 / 16.20 / **23.31** / 16.16 ms, with an untrimmed 74.72 ms outlier in C. This is blur latency only.
- **Constructed failures.** On 4K alternating 127/128 and 0/255, the first 8,180 and second 261 checks and eight edge checks ran out. `rim` one-shot A/B medians were 16.83/17.02 and 16.80/16.92 ms, with B p95 of 18.11 and 17.84 ms. The old guard medians exceeded 55 and 38 ms. `rim` missed 1,454,211 and 3,182,154 RGB roundings vs Precise's 1,439,059 and 3,167,409. Their values lie extremely close to half-codes. Peak error reached 0.500016707 and perimeter accuracy regressed. A [kernel-sign witness](results/counterexample.csv) defeats both adaptive variants, `balanced3` and Precise at all six strengths. At σ64 each emitted 205 for 204.499975. [Stress trials](results/stress_66239.csv.gz) · [Scores](results/quality_stress.csv)
- **Other sizes.** At σ64 on the 200 previously used [BSDS500 test photos](https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/bsds/) the miss counts were 64 for `rim`, 52 for `tier3`, 70 for `balanced3`, 102 for guard and 1,010 for Precise. Both adaptive paths passed 199/200 strict checks against Precise. The exception was 388006 with a peak loss of 0.000000519 code. All 600 archived Precise, thin and guard hashes matched. Both paths passed all 12 comparisons against Precise on two native 1080p crops at σ16 through 96. The timing advantage varies. At σ96 `balanced3` took 5.28/5.26 ms once vs 5.52/5.61 for `tier3`, with 39 vs 3 misses. Step width drift stayed below 0.8% and σ64 comb error was 0.03125 code. [Berkeley](results/quality_test.csv) · [Widths](results/quality_width.csv) · [Steps](results/steps.csv)
- **Reference.** Opaque RGBA8 photos, encoded channel values, normalized sampled Gaussian through ±5σ on each axis, replicated edges. Full-frame [independent FP64 FFT](../quality.py) checked against direct sums at 17×19 positions per case. Native probe gap ≤5.41×10⁻¹³ code. All 1,274 distinct disagreements among the eight main paths were [recomputed directly from source pixels](results/decisions.csv.gz) and verified against miss-count differences. Strict comparisons require PSNR at least as high, and p99 absolute error, perimeter RMSE and peak no higher, separately per image. Corners count twice for perimeter statistics. The parent [truncation experiment](../results/sensitivity.csv) shows why this precision claim depends on the chosen Gaussian support.
- **Protocol.** Apple M3 8 GB, macOS 26.3, Apple Clang 17, one unpinned CPU thread, warm process. The four newly used photos were center cropped at 1:1 from [Fronalpstock](https://commons.wikimedia.org/wiki/File:Fronalpstock_big.jpg), [Manhattan](https://commons.wikimedia.org/wiki/File:Manhattan_Skyline_-_panoramio.jpg), [Kyoto](https://commons.wikimedia.org/wiki/File:Kyoto_Yuhisai_Koudoukan_japanese_garden-c.JPG) and a [night market](https://commons.wikimedia.org/wiki/File:DZ6_1745_Night_market_alley_lined_with_colorful_food_stalls_and_empty_sidewalk_seating_lit_by_neon_signs_and_warm_lanterns.jpg). [Source and decoded hashes](photos.txt). The two resized development photos are separate. [Timing](measure.py) shuffles jobs and rotates inputs, discards two sweeps, then records seven visits per native photo, 13 per stress case and five for other sets. p95 pools visits within each launch. Calls include binding overhead, all reads, writes and corrections. External input and output buffers are preallocated. Decode, display, checking and hashes are outside the clock. Sample every output, hash warm and last visits, check full hashes again during independent evaluation. Repetition measures variability on this machine.

## Prior work and what remains

Mirrored polyphase evaluation is established in Mou's 1996 work cited by the [Xilinx FIR Compiler guide](https://docs.amd.com/api/khub/documents/l8wZ2cAEpOBIhCmXdfe1VQ/content#page=33) and in [interpolator implementations](https://patents.google.com/patent/US6718354B1/en). Spline pyramids, multiscale convolution fitting, phase artifacts and variance-corrected resampling have precedents in [Unser et al.](https://bigwww.epfl.ch/publications/unser9305.pdf), [Convolution Pyramids](https://pages.cs.huji.ac.il/danix-lab/cglab/projects/convpyr/data/convpyr-small.pdf), [Kraus](https://www.jvrb.org/jvrb/en/article/view/6.2009.6) and [ImageJ](https://github.com/imagej/ImageJ/blob/v1.54p/ij/plugin/filter/GaussianBlur.java#L234-L260). See also [SIMD Gaussian comparisons](https://www.mdpi.com/2076-3417/14/11/4664), [biased NEON rounding in QNNPACK](https://github.com/pytorch/QNNPACK/blob/master/src/requantization/fp32-neon.c#L80-L99) and [Ziv's adaptive precision strategy](https://research.ibm.com/publications/fast-evaluation-of-elementary-mathematical-functions-with-correctly-rounded-last-bit).

The accelerated path uses a packed output-rounding test to choose between phase-fitted Gaussian queries on two already resident analysis grids for the **same** requested σ and output location. The fixed-grid comparison measures what the second decision buys. The tuned projection control and stage costs separate this from established synthesis optimizations. The next decisive test is a frozen error-versus-latency sweep on another CPU with fresh native material and a tuned recursive or sliding-DCT challenger. Include hard periodic frames and vary the Gaussian support. A universal rounding claim is already falsified.

## Run

On Apple Silicon with the Xcode command-line tools, use the pinned Python dependencies in the parent study. The tested interpreter was Python 3.14.3. The demo accepts opaque photos 2–8192 pixels per axis, disjoint input and output only, integer σ in steps of 16 from 16 through 96, and writes a new PNG. Only the scratch build is patched.

```sh
cd benchmarks/research/gaussian/challenge
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r ../requirements.txt
export PYTHONPATH=.. PYTHONDONTWRITEBYTECODE=1
bash build.sh "$work/demo"
python3 render.py "$work/demo" ../../../../docs/assets/tokyo_neon.jpg "$work/out.png" --sigma 64 --method rim
shasum -a 256 -c results.sha256
python3 report.py | diff - results/summary.txt
```

For fresh measurements run `bash replay.sh "$work/replay"`. It checks the [parent source manifest](original.sha256), fetches public inputs into scratch and writes new results there. [ASan and UBSan](results/sanitizer.txt) checked 1,218 main experimental plans twice each on padded, misaligned disjoint buffers. A separate clean build rendered the alpine PNG with `rim`, `tier3` and `balanced3` and reproduced all three measured pixel hashes.
