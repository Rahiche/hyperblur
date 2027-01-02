# CPU blur contenders on 300 held-out photos

**Historical run.** HyperBlur here used the fitted reconstruction. See the [AVX2 and NEON rerun](../cpu-dispatch) for the current default and the [earlier source revision](../../cpu/photos/dispatch#earlier-source-revision) for exact replay.

[Current HyperBlur vs ImageJ and all contenders](../cpu-rematch) · [Methods, versions and replay](../../cpu/photos/contenders) · [Full summary](summary.csv) · [Frozen settings](selection.json) · [Earlier three-host study](../../cpu/photos#three-cpu-comparison)

**HyperBlur beat the matched OpenCV and ImageJ paths at all five strengths. A specialized AVX2 implementation beat HyperBlur at every strength.** This counterexample rules out a claim that the fitted library was the fastest CPU implementation at this quality. It also shows how much the choice of low-resolution filter and output reconstruction can matter.

## Which implementation won?

Each timing cell gives median milliseconds / PSNR in dB, measured in the same session. We chose the fastest AVX2 grid passing the original quality rule on calibration at each sigma. Every selected grid passed again on evaluation. The last columns show the AVX2 advantage over HyperBlur, its timing wins and the number of images meeting all three per-photo quality tolerances out of 300. The advantage is the reciprocal of the stored paired ratio, with its interval inverted. Grid labels give reduction spacing × output knot spacing.

| σ | AVX2 grid | AVX2 | HyperBlur | OpenCV | ImageJ | AVX2 advantage [95% interval] | AVX2 wins | Strict photos |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 16 | 4 × 4 | 4.31 / 58.84 | 8.68 / 58.83 | 9.24 / 58.81 | 104.14 / 58.91 | 2.00× [1.99–2.01] | 300 | 300 |
| 32 | 8 × 8 | 1.85 / 58.80 | 3.50 / 58.82 | 7.39 / 58.78 | 100.49 / 58.91 | 1.90× [1.89–1.91] | 300 | 300 |
| 48 | 16 × 16 | 1.19 / 58.48 | 4.04 / 58.86 | 6.95 / 58.43 | 95.31 / 58.91 | 3.40× [3.38–3.41] | 300 | 208 |
| 64 | 16 × 16 | 1.20 / 58.77 | 1.95 / 58.80 | 6.98 / 58.74 | 92.46 / 58.91 | 1.62× [1.60–1.62] | 300 | 300 |
| 96 | 16 × 32 | 1.08 / 58.66 | 2.08 / 58.85 | 7.03 / 58.87 | 90.00 / 58.91 | 1.93× [1.92–1.95] | 300 | 285 |

**The clearest result is σ64.** The AVX2 16 × 16 control was faster on every image. All 300 photos stayed within 0.25 dB of HyperBlur, even with the additional p99 and edge limits. The one-worker, 15-photo repeat gave 1.22 ms versus 1.94 ms. A finer 8 × 16 variant took 1.435 ms and scored 58.84 dB. It was faster on every photo, meeting the directional tolerance on all 300 and equaling or improving all three recorded error measures on 238. The strict rule counted 291 matches because the other nine exceeded 0.5 dB **in the rival's favor**.

**The trade-off is larger at σ48.** The 16 × 16 grid passed the aggregate rule but met the per-image limits on only 208 photos. With 8 × 16 it reached 294 matches, taking 1.39 ms against HyperBlur's 4.04 ms. At σ96 the more accurate 16 × 16 alternative scored 58.88 dB at 1.25 ms and matched all 300. The 16 × 32 alternative won on elapsed time.

**ImageJ was slightly closer to the reference.** Its default RGB blur scored about 58.91 dB throughout. HyperBlur's paired speed ratios versus ImageJ were 12.00×, 28.50×, 23.57×, 47.43× and 43.27×. Both tested ImageJ accuracy settings passed at every strength. The libblur, FFmpeg and CImg configurations missed the aggregate fidelity requirements. At σ16, for example, libblur Stack Blur took 3.14 ms but scored 51.04 dB against 58.83 dB for HyperBlur. The strict and directional aggregate rules selected the same sets of implementations on the held-out split.

## All contenders at σ64

Here the ratio is **rival time divided by HyperBlur time**, as in the CSV. The fastest absolute result at 1.06 ms missed the quality rule. See the [method key](../../cpu/photos/contenders#implementations-and-timing-boundaries) for API and conversion details.

| σ64 implementation | ms | dB | Measured σ | Match | HB speed ratio | HB wins |
|---|---:|---:|---:|:---:|---:|---:|
| `area16x32` | 1.06 | 57.74 | 64.38 | no | 0.55× | 0 |
| `area16x16` | 1.20 | 58.77 | 64.18 | yes | 0.62× | 0 |
| `area8x16` | 1.43 | 58.84 | 64.18 | yes | 0.74× | 0 |
| `hb` | 1.95 | 58.80 | 63.98 | ref | — | — |
| `fast` | 3.78 | 50.09 | 64.18 | no | 1.94× | 300 |
| `stack` | 3.82 | 50.09 | 64.18 | no | 1.97× | 300 |
| `next` | 5.12 | 52.64 | 65.16 | no | 2.63× | 300 |
| `q16` | 6.98 | 58.74 | 64.18 | yes | 3.58× | 300 |
| `ff1` | 9.18 | 37.77 | 64.38 | no | 4.71× | 300 |
| `boxes` | 9.63 | 44.73 | 65.94 | no | 4.95× | 300 |
| `ff6` | 16.66 | 40.28 | 64.38 | no | 8.58× | 300 |
| `imagej` | 92.46 | 58.91 | 64.18 | yes | 47.43× | 300 |
| `imagej-tight` | 94.62 | 58.92 | 64.18 | yes | 48.58× | 300 |
| `vyv` | 136.64 | 55.76 | 64.18 | no | 70.32× | 300 |

The independent [AVX2 comparison](../../cpu/photos/contenders/pyramid.cpp) uses ordinary block means, sampled Gaussian weights, and packed bilinear reconstruction. It supports these specific divisible dimensions and runs on an AVX2/FMA CPU. It has no HyperBlur plan, phase balancing or spline reconstruction. A separate float64 implementation checked all 27 grid/strength combinations. Every output differed by at most one channel level with worst mean absolute error below 0.0033. This local check isolates implementation error on one diagnostic input. The photo results are the comparison against a Gaussian.

These are results of complete implementations with different SIMD strategies. This study cannot attribute the lead to a specific mathematical step. It does not evaluate the AVX2 control on Arm, arbitrary dimensions, JPEG pipelines, HDR, GPU or live rendering. It cannot establish global leadership for any implementation.

## Evidence and interpretation

- Google Compute Engine provided a separate N2 standard machine in us-central1-a with 8 vCPUs, 32 GiB memory and four guest cores on an Intel Cascade Lake Xeon at 2.80 GHz. Four workers used one thread per request. Measurements in this directory cover decoded pixels only. The [Intel, AMD and Arm study](../../cpu/photos) separately evaluates JPEG pipelines and Blender.
- The [manifest](../cpu-photos/manifest.csv) defines all sources, positions and encoded inputs. Every input passed the original PNG and JPEG hash checks. The [settings](settings.json) record software, binary hashes and untimed whole-frame checks of the independent AVX2 code. The [source hashes](sources.sha256) identify the measured implementations.
- [Calibration](cal.csv.gz) contains 30 photos and two repetitions per setting. The [eight step phases](edges.csv.gz) test horizontal and vertical effective sigma. [Evaluation](test.csv.gz) contains 300 new photos with three trials each. [Single-worker repeats](solo.csv.gz) cover 15 of the 300 at σ16 and σ64.
- Each row in the raw photo files stores manifest index `i`, pinned `cpu`, `sigma`, method `name`, sampled RGB `psnr`, 99th percentile and maximum absolute channel error, outer-edge RMSE, trial median `ms` and individual trials `t0`, `t1`, and where applicable `t2`. For each output, the independent clamped Gaussian reference uses double precision and ±5σ support over all source pixels needed by the roughly 24,000 measured output positions.
- The [summary](summary.csv) gives medians across photos. Its `speed` column always divides the rival time by HyperBlur time **per photo** and then takes the median. Above 1× favors HyperBlur. `ci_low` and `ci_high` are photo bootstrap limits. `faster`, `slower` and `ties` count HyperBlur outcomes. Timing includes all photos regardless of quality.
- `both_strict` and `both_atleast` implement the [two quality rules](../../cpu/photos/contenders#protocol-and-decision-rules) on both calibration and the indicated split. Neither label requires every photograph to match. `db` is median HyperBlur PSNR minus rival PSNR. `abs_db90` is the 90th percentile absolute difference.
- For each photo, `strict_images` requires absolute gaps ≤0.5 dB in PSNR and ≤0.25 byte in both p99 and edge RMSE. `close_025` halves the PSNR tolerance. `rival_faster_strict` counts strict matches where the rival also won. `strict_subset_speed` is descriptive, reported only for 30 or more such quality matches. `rival_ok_images` and `rival_faster_ok` use the one-sided rule. `rival_faster_no_loss` requires the rival to win on time with no recorded loss on any of the three metrics. These per-image counts are separate from the width test.

## Verification

From the repository root, use the standard library for the first command. The second recomputes the 4,000-draw bootstrap intervals with NumPy and expects the exact source revision. Both recompute calibration choices, check photo pairing, CPU assignment and trial medians, and compare the HyperBlur and OpenCV error records with the earlier Intel run.

```sh
python3 benchmarks/cpu/photos/contenders/analyze.py
python3 benchmarks/cpu/photos/contenders/analyze.py --bootstrap --check-sources
```
