# Wide Gaussian blur on one M3 CPU thread

**A fresh 3840×2160 RGBA8 frame at σ64 took 18.85 ms including plan creation and destruction.** HyperBlur Precise took 52.87 ms. A new, aggressively optimized implementation of the Precise algorithm took 26.46 ms. A separate process with a clean rebuild measured 17.89, 50.67 and 25.33 ms respectively. The new filter matched or improved all four full-frame error measures on all six 4K photo inputs at this width. All six were resized to 4K from smaller photographs.

This is an opt-in CPU precision experiment. Default HyperBlur took 2.76 ms in the first comparison and is still the speed choice at lower accuracy. There is no claim about GPU leadership, visual preference, or universal rounding.

[Implementation](experiment.cpp) · [Reduction and fitted filters](spline.h) · [Algorithm and protocol](METHODS.md) · [Audited tables](results/summary.txt) · [Raw trials](results) · [Replay](replay.sh)

## What changed

Use the same reduced image twice. First compute the blur at widely spaced knots. Then use the reduced image to answer individual high-precision queries wherever packing the output detects a possible rounding change. The phase filters are fitted to the **actual discrete Gaussian and actual reduction stencil**, so the second query bypasses interpolation. A positive 19-tap integer filter retains every fourth sample along each axis. Dyadic stages increase the spacing to eight at σ32 and sixteen at σ64. A single floating-point bias exposes both the provisional byte and a rounding test in the same NEON register. Boundary uncertainty can still trigger direct source work.

The recommended configuration is `DEEP=1` and `--method guard`. All results below use that combination unless explicitly labeled otherwise. It accepts integer σ from 16 through 96 in steps of 16. No production dispatch changed.

## Full input to full output

Each cell gives median milliseconds in two separate launches, using four rotating Kodak inputs and no cross-frame image reuse. Each case has a discarded sweep and three timed visits per photo. `Once` includes planning, rendering and destruction. `Reuse` keeps only the plan and working storage. Both exclude image decoding and display. [First launch](results/rotating_deep.csv) · [Second launch](results/rotating_repeat.csv)

| Size | σ | Precise once | Optimized Precise once (`thin`) | New once | New reuse |
|---|---:|---:|---:|---:|---:|
| 1344×864 | 64 | 8.65 / 7.96 | 3.57 / 3.51 | 3.17 / 3.09 | 2.44 / 2.39 |
| 1920×1080 | 64 | 14.29 / 13.53 | 6.92 / 6.56 | 5.24 / 5.05 | 4.55 / 4.20 |
| 1920×1080 | 96 | 16.28 / 15.37 | 6.23 / 5.68 | 5.76 / 5.40 | 4.76 / 4.40 |
| 3840×2160 | 16 | 70.89 / 68.43 | 51.76 / 50.83 | 34.60 / 32.87 | 32.27 / 30.74 |
| 3840×2160 | 64 | 52.87 / 50.67 | 26.46 / 25.33 | **18.85 / 17.89** | **17.41 / 16.60** |
| 3840×2160 | 96 | 57.24 / 54.88 | 24.95 / 24.05 | 19.66 / 18.43 | 18.00 / 17.05 |

The `thin` challenger streams the original projection into eight live accumulators, groups output phases, vectorizes the perimeter and narrows its rounding trigger. It matched Precise's bytes on every rotated image. The even more aggressive `bare` drops perimeter correction. At 4K σ64 it still needed 24.44 / 23.36 ms once. At 1080p σ96 it beat the new one-shot path in both launches. At 4K σ64 across **six** images with seven timed visits each, paired median reuse speedup was 2.97× / 3.00× vs Precise and 1.44× / 1.46× vs thin. [Run A](results/deep_3565.csv) · [Run B](results/deep_8123.csv)

## Held-out test

The final configuration and timing protocol were fixed before scoring the 200 [Berkeley BSDS500 test photographs](https://www2.eecs.berkeley.edu/Research/Projects/CS/vision/bsds/). Each is 481×321 or 321×481. Evaluate five strengths on the native images. Shuffle two warmup and seven measured visits per case in each of two processes. Take the median per photo, then the median of paired speed ratios. Intervals resample photos on this device. [Launch A](results/berkeley_4907.csv.gz) · [Launch B](results/berkeley_52923.csv.gz) · [Scores](results/quality_berkeley.csv.gz)

| σ | New ms A | Speed vs Precise A / B | Speed vs thin A / B | 95% interval vs thin A | Strict passes vs Precise |
|---|---:|---:|---:|---:|---:|
| 16 | 0.426 | 2.61× / 2.62× | 1.78× / 1.80× | 1.77–1.80 | 197/200 |
| 32 | 0.336 | 3.02× / 3.02× | 1.67× / 1.66× | 1.65–1.68 | 200/200 |
| 48 | 0.337 | 3.30× / 3.29× | 1.47× / 1.46× | 1.45–1.48 | 199/200 |
| 64 | 0.315 | 3.81× / 3.78× | 1.29× / 1.29× | 1.26–1.32 | 199/200 |
| 96 | 0.322 | 4.04× / 4.02× | 1.20× / 1.18× | 1.17–1.23 | 200/200 |

On **463,203,000 RGB channel values**, 507 outputs exceeded half a code of error versus 5,125 for Precise. Both had median 58.922455 dB. Recomputing every disagreement directly from the source localized the difference to 4,974 single-byte decisions. The new result was closer 4,796 times and Precise was closer 178 times. [Source-dot verification](disputes.py) · [All disagreements](results/disputes.csv.gz)

The [project’s strict test](../../cpu/photos/precision/README.md) requires PSNR at least as high and p99, boundary RMSE and peak no higher, separately on every case without tolerance. **995/1,000 passed.** The worst losses were 2.70×10⁻¹⁰ dB in PSNR and 0.00000240 code in peak. No p99 or boundary regressions. Every case passed the older per-image tolerance checks. Default had 14,409,133 misses and a worst error of 1.4261 codes. Under the looser 40 dB and eight-code budget a faster approximate mode is a serious alternative.

The [24 Kodak photos](https://r0k.us/graphics/kodak/) supplied an earlier test set, subsequently used to evaluate the third reduction stage. All 120 photo-strength cases passed the four error comparisons against Precise and both ImageJ settings. Miss counts were 209 for the new path, 1,782 for Precise, 72,154 for tight ImageJ and 1,847,539 for standard ImageJ. All 34 additional photo cases and all 36 rotating cases passed vs Precise. On the six 4K images at σ64 the corresponding counts were 218 vs 1,716. The step probe's largest width drift was 0.79%. The axial σ64 comb deviated from its expected mean by 0.03125 code. [Step tests](results/quality_steps_deep.csv)

## What did not survive the tests

- **Plain resampling.** On ten development cases, simple variance subtraction produced 3,532 misses, four boxes 463 and six boxes with the fitted FIR 344. Adding the narrow recheck reduced 344 to 52 at a median 18% time cost. The packed detector with a wider trigger gave identical outputs to a conventional vector residual test on those ten cases, with a 1.28× median speed advantage. The thresholds differ slightly. [Controls](results/control_compact.csv) · [Scores](results/quality_control.csv)
- **Extra setup.** Precomputing all edge folds lost to thin on several one-shot cases. Folding only requested phases removed those tables. The third reduction stage then reduced σ96 4K reuse time from 21.26 to 17.89 ms in run A. It traded some accuracy for speed. Kodak σ64/96 misses increased from 58 to 100. Dropping interior rechecks altogether reached 15.69 ms at 4K σ64 but failed three of 48 Kodak cases at σ64/96. An early third-stage indexing error darkened even a constant image. Those trials were discarded, the intermediate height was corrected, and both launches and scoring were rerun.
- **Half-code patterns.** Only 19/24 constructed stress cases passed the strict test. On alternating 127/128 at σ96 the new path took 3.30 ms vs 1.76 ms for thin. Many predictions land on rounding boundaries and exhaust the recheck budget. A [kernel-sign construction](results/envelope_deep.csv) defeats nearest-byte rounding at every supported strength. The numerical ideal pre-rounding error estimate below 0.000194 code does not certify floating-point behavior.
- **Target dependence.** The CPU target is a normalized sampled Gaussian truncated at ±5σ with replicated edges. Rescoring the same Kodak bytes against ±8σ gave 118/120 strict passes and 3,494 vs 4,840 misses. Against ±4σ the new path had 341,739 vs 340,549 misses and only 2/120 strict passes. The comparison changes even though both median PSNRs round to 58.9221 dB. [All four truncations](results/sensitivity.csv)

## Related work and next test

Least squares spline reduction and shifted phases are established in [Unser et al.](https://bigwww.epfl.ch/publications/unser9305.pdf) and [shifted spline pyramids](https://bigwww.epfl.ch/publications/mueller9801.pdf). [Kraus](https://www.jvrb.org/jvrb/en/article/view/6.2009.6) designs pyramid filters to suppress phase artifacts. [Convolution Pyramids](https://pages.cs.huji.ac.il/danix-lab/cglab/projects/convpyr/data/convpyr-small.pdf) optimizes multiscale filters for large kernels. [ImageJ](https://github.com/imagej/ImageJ/blob/v1.54p/ij/plugin/filter/GaussianBlur.java#L234-L260) already corrects variance through downsampling and expansion. [Getreuer](https://www.ipol.im/pub/art/2013/87/) covers fast alternatives and boundary conditions. The existing [Precise](../../../native/cpu/src/precision.cpp) supplies synthesis and the idea of resolving doubtful perimeter bytes. Adaptive numerical precision and biased SIMD rounding have precedents in [Ziv](https://doi.org/10.1145/114697.116813) and [QNNPACK](https://github.com/pytorch/QNNPACK/blob/master/src/requantization/fp32-neon.c#L80-L99).

The engineering question left open is whether a packed rounding detector paired with arbitrary-phase queries of the same integer-derived lattice gives a repeatable speed advantage at very low rounding-error rates. This study establishes a local implementation win. The most decisive next test is a frozen head-to-head on a second architecture and native-resolution images against a tuned recursive or sliding-DCT implementation and the same recheck strategy grafted onto Precise, varying the allowed miss rate. Compare at matched miss rate, peak and boundary error, including worst-case latency. [Weave](../../weave/ARCHITECTURE.md) and platform GPU rendering occupy different hardware and accuracy regimes.

## Run locally

Measured on an 8 GB Apple M3, macOS 26.3 arm64, Apple Clang 17.0.0, Python 3.14.3 and OpenJDK 24.0.1. Use a new scratch directory. The PNG demo needs Apple Silicon, the Xcode command-line tools, NumPy and Pillow. It accepts opaque images and refuses to overwrite output.

```sh
cd benchmarks/research/gaussian
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r requirements.txt
DEEP=1 bash build.sh "$work/demo"
python3 render.py "$work/demo" ../../../docs/assets/tokyo_neon.jpg "$work/blur.png" --sigma 64
python3 report.py | diff - results/summary.txt
```

For a full independent run, use the same environment with a JDK and run `bash replay.sh "$work/replay"`. It verifies local [source and input hashes](inputs.sha256), downloads the public data and ImageJ outside the tree, and writes new results under the scratch directory. All three configurations passed 702 ASan/UBSan method-size-strength checks apiece with odd sizes, padding, misalignment and in-place calls. [Detailed methods and file map](METHODS.md)
