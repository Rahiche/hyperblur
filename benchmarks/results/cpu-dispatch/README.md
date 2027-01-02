# HyperBlur on AVX2 and Arm NEON

[Current HyperBlur vs ImageJ and all contenders](../cpu-rematch) · [Native CPU library](../../../native/cpu) · [Study design and replay](../../cpu/photos/dispatch) · [Photo manifest](../cpu-photos/manifest.csv) · [Earlier fitted results](../../cpu/photos) · [Original AVX2 experiment](../cpu-contenders)

**The new default was 1.42× to 3.06× faster on decoded pixels across all 15 CPU and blur-strength combinations.** It met the individual quality limits against the previous fitted reconstruction on every held-out photo at all five strengths. With full JPEG decoding and encoding, speedups ranged from 1.04× to 1.38×.

At σ64 the new filter took **0.92, 0.66 and 1.34 ms** on Intel Xeon, AMD EPYC and Arm Ampere Altra, respectively. Median PSNR was 58.77 dB for the new filter and 58.80 dB for fitted. Both used the same 16-pixel input grid. The optional fast mode trades fidelity for speed at two other strengths.

![Speedup of the default over fitted on decoded pixels and JPEGs, by machine and blur strength](comparison.svg)

## Default vs previous implementation

Both plans were timed in the **same process, shared library and randomized blocks** on each machine. The former filter is available as `HYPERBLUR_FITTED`. The speedup reflects changes to reconstruction, filtering, storage and SIMD together. This experiment does not isolate the instruction set alone.

Times are median milliseconds for one 1344 × 864 frame. Each speedup is the median of 300 per-photo ratios of fitted time to default time, so dividing the rounded medians can give a different answer. Brackets show 95% intervals from 4,000 paired photo bootstrap draws. Wins count strictly faster photos out of 300. JPEG columns include full Q95 decode, conversions, blur and full-size Q90 encode in memory.

| CPU | σ | Default ms | Fitted ms | Speedup [95% interval] | Wins | JPEG ms | Fitted JPEG ms | JPEG speedup [95% interval] | JPEG wins |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Intel | 16 | 3.06 | 6.99 | 2.28× [2.28–2.29] | 300 | 13.78 | 17.83 | 1.301× [1.297–1.306] | 300 |
| Intel | 32 | 1.35 | 2.82 | 2.11× [2.09–2.12] | 300 | 11.96 | 13.56 | 1.136× [1.133–1.139] | 300 |
| Intel | 48 | 1.46 | 3.30 | 2.26× [2.24–2.28] | 300 | 12.05 | 13.94 | 1.163× [1.160–1.167] | 300 |
| Intel | 64 | 0.92 | 1.51 | 1.64× [1.62–1.66] | 298 | 11.54 | 12.33 | 1.071× [1.068–1.075] | 298 |
| Intel | 96 | 0.95 | 1.64 | 1.74× [1.71–1.76] | 300 | 11.45 | 12.40 | 1.078× [1.075–1.081] | 298 |
| AMD | 16 | 2.12 | 6.49 | 3.06× [3.05–3.07] | 300 | 11.40 | 15.78 | 1.384× [1.379–1.390] | 300 |
| AMD | 32 | 0.97 | 2.65 | 2.74× [2.72–2.75] | 300 | 10.16 | 11.82 | 1.164× [1.161–1.168] | 300 |
| AMD | 48 | 1.06 | 3.06 | 2.87× [2.85–2.89] | 300 | 10.22 | 12.22 | 1.196× [1.192–1.199] | 300 |
| AMD | 64 | 0.66 | 1.30 | 1.98× [1.95–2.00] | 300 | 9.84 | 10.38 | 1.064× [1.063–1.067] | 300 |
| AMD | 96 | 0.66 | 1.40 | 2.11× [2.09–2.14] | 300 | 9.78 | 10.51 | 1.076× [1.073–1.078] | 299 |
| Arm | 16 | 4.14 | 8.61 | 2.09× [1.98–2.10] | 300 | 17.93 | 22.32 | 1.244× [1.240–1.247] | 300 |
| Arm | 32 | 1.86 | 3.59 | 1.93× [1.92–1.93] | 300 | 15.43 | 17.16 | 1.114× [1.112–1.115] | 300 |
| Arm | 48 | 2.15 | 4.11 | 1.91× [1.90–1.92] | 300 | 15.69 | 17.64 | 1.127× [1.126–1.129] | 300 |
| Arm | 64 | 1.34 | 1.92 | 1.42× [1.42–1.43] | 300 | 14.84 | 15.42 | 1.039× [1.038–1.040] | 300 |
| Arm | 96 | 1.40 | 2.08 | 1.48× [1.47–1.49] | 300 | 14.85 | 15.56 | 1.045× [1.044–1.046] | 300 |

Across 4,500 combinations of photo, strength and CPU, the new default won **4,498** decoded comparisons and **4,495** JPEG comparisons. The same 300 subjects recur across strengths and machines. The main workload ran four independent requests, each pinned to its own core. A separate single-worker check on 15 photos at σ64 found decoded speedups of 1.73×, 2.17× and 1.45× in Intel, AMD and Arm order.

Codec costs explain the smaller end-to-end gain. For example, on AMD at σ64 the default spent a median 6.59 ms decoding and converting, 0.64 ms filtering and 2.54 ms encoding. Individual stage medians need not sum to the median total. This test uses full decode throughout.

## How close was the image quality?

Each output was compared to an unrounded, clamped, separable FP64 Gaussian truncated at five sigma. The score covers RGB on about 24,000 positions per frame, including boundaries. A photo passes when the two methods' absolute PSNR gap is at most 0.5 dB and the gaps in p99 error and edge RMSE are each at most 0.25 byte. The separate [aggregate rule](../../cpu/photos/dispatch#measurements) also checks blur width and both calibration and test splits. The reported errors measure distance to the reference. Pixels can differ between methods.

The following decoded results agreed across the three hosts. The signed Δ is the median paired default PSNR minus fitted PSNR. The next column shows the 90th percentile of the absolute difference. Error columns are in byte levels. Step width uses the 10–90% transition across both axes and eight offsets.

| σ | Default dB | Fitted dB | Paired Δ dB | p90 abs Δ dB | Within 0.25 dB | Default p99 | Default edge RMSE | Step σ | Worst width error |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16 | 58.841 | 58.825 | 0.014 | 0.042 | 300 | 0.529 | 0.292 | 16.07 | 1.60% |
| 32 | 58.803 | 58.817 | -0.010 | 0.062 | 298 | 0.542 | 0.295 | 32.14 | 1.20% |
| 48 | 58.891 | 58.856 | 0.036 | 0.050 | 300 | 0.508 | 0.291 | 47.99 | 0.84% |
| 64 | 58.770 | 58.803 | -0.021 | 0.082 | 300 | 0.552 | 0.297 | 64.18 | 1.20% |
| 96 | 58.883 | 58.851 | 0.033 | 0.048 | 300 | 0.512 | 0.291 | 96.37 | 0.79% |

The largest per-photo decoded differences between default and fitted were 0.49337 dB in PSNR, 0.09884 byte in p99 error and 0.01424 byte in edge RMSE. For re-decoded JPEG outputs they were 0.14966 dB, 0.03242 byte and 0.03467 byte. Scores on these opaque photos do not guarantee the same behavior for transparency, HDR, other dimensions or untested radii.

## Optional fast mode

`HYPERBLUR_FAST` uses a coarser grid at σ48 and wider reconstruction spacing at σ96. Both configurations passed the aggregate comparison with fitted. On decoded photos its PSNR fell more than 0.5 dB below fitted on **92 of 300** photos at σ48 and **15 of 300** at σ96. Choose default for the closer match. All match counts below use the individual limits above.

| CPU | σ | Fast ms | vs fitted [95% interval] | Δ dB vs fitted | Matched vs fitted | vs default | Matched vs default |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Intel | 48 | 0.93 | 3.56× [3.52–3.60] | -0.391 | 208 | 1.59× | 190 |
| Intel | 96 | 0.85 | 1.93× [1.92–1.95] | -0.191 | 285 | 1.11× | 282 |
| AMD | 48 | 0.64 | 4.82× [4.76–4.87] | -0.391 | 208 | 1.68× | 190 |
| AMD | 96 | 0.58 | 2.42× [2.40–2.46] | -0.191 | 285 | 1.15× | 282 |
| Arm | 48 | 1.34 | 3.06× [3.04–3.08] | -0.391 | 208 | 1.60× | 190 |
| Arm | 96 | 1.25 | 1.67× [1.65–1.68] | -0.191 | 285 | 1.12× | 282 |

At σ16, 32 and 64 both modes run the same algorithm and produced identical recorded errors. Repeating those identical settings under separate names gave paired decoded time ratios that differed from 1 by up to 5.0%. Treat small timing differences cautiously. The bootstrap intervals represent variation over photos on one VM per platform. They do not capture run-to-run effects, memory placement or other machine models.

## Same-session OpenCV and Blender controls

Ratios here divide each competitor's time by the **new default** time. The decoded OpenCV column specifies the reduction factor of the padded float pipeline. All displayed comparisons passed the aggregate rule. The two match counts refer to decoded photos passing the individual limits out of 300. JPEG ratios use the previously frozen full-decode settings.

| CPU | σ | OpenCV | CV ms | vs CV | CV matches | Blender ms | vs Blender | Blender matches | JPEG vs CV | JPEG vs Blender |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Intel | 16 | q4 | 7.86 | 2.57× | 300 | 32.32 | 10.56× | 300 | 1.25× | 3.14× |
| Intel | 32 | q8 | 6.30 | 4.70× | 300 | 28.37 | 21.08× | 300 | 1.43× | 3.27× |
| Intel | 48 | q8 | 6.42 | 4.42× | 300 | 27.03 | 18.51× | 245 | 1.39× | 3.14× |
| Intel | 64 | q16 | 6.04 | 6.59× | 300 | 27.09 | 29.52× | 300 | 1.47× | 3.29× |
| Intel | 96 | q16 | 6.09 | 6.46× | 300 | 26.85 | 28.44× | 231 | 1.47× | 3.28× |
| AMD | 16 | q4 | 6.09 | 2.87× | 300 | 32.30 | 15.25× | 300 | 1.22× | 3.66× |
| AMD | 32 | q8 | 4.54 | 4.75× | 300 | 28.80 | 29.75× | 300 | 1.37× | 3.75× |
| AMD | 48 | q8 | 4.69 | 4.40× | 300 | 27.53 | 25.89× | 245 | 1.33× | 3.62× |
| AMD | 64 | q16 | 4.24 | 6.53× | 300 | 27.58 | 42.02× | 300 | 1.38× | 3.75× |
| AMD | 96 | q16 | 4.32 | 6.58× | 300 | 27.37 | 41.24× | 231 | 1.39× | 3.74× |
| Arm | 16 | q4 | 9.03 | 2.19× | 300 | 156.52 | 37.78× | 300 | 1.18× | 9.48× |
| Arm | 32 | q8 | 7.87 | 4.23× | 300 | 150.69 | 81.02× | 300 | 1.39× | 10.64× |
| Arm | 48 | q8 | 8.33 | 3.86× | 300 | 149.01 | 69.31× | 245 | 1.38× | 10.36× |
| Arm | 64 | q16 | 8.02 | 5.99× | 300 | 149.09 | 111.28× | 300 | 1.46× | 10.96× |
| Arm | 96 | q16 | 8.13 | 5.82× | 300 | 148.64 | 106.38× | 231 | 1.46× | 10.92× |

- At σ48 the original OpenCV **q16** comparison failed calibration because the default scored 0.524 dB higher in the median paired difference. Its decoded ratios were 4.10×, 3.95× and 3.75× on Intel, AMD and Arm. The table labels the prespecified **q8** control separately. All 300 photos matched it. For JPEG the original q8, q8, q16, q16 and q16 settings met the per-image limits on 257, 300, 293, 300 and 300 photos, respectively.
- Cheaper OpenCV byte paths can win. At σ16 on Intel the m8 path took 1.96 ms at 53.02 dB against 3.06 ms at 58.84 dB. Every lower-precision control failed the aggregate quality rule.
- Blender times include compiled input conversion, the isolated [Blender 5.4 downsampled Fast Gaussian CPU loops](../../cpu/photos/blender) and rounded byte output. The σ64 float core alone took 23.17, 25.19 and 144.39 ms on Intel, AMD and Arm. These are serial adapter results. They exclude application startup and compositor graph scheduling. The score tests 8-bit output, without establishing equal floating-point precision.
- The earlier [ImageJ and CPU contenders](../cpu-contenders) run used a fixed-size AVX2 control that inspired this production path. For all 1,500 decoded fast-mode results on each machine, PSNR, p99, maximum error and edge RMSE agreed with that control on matching grids to five decimal places. This checks sampled errors, without implying pixel identity. Its timings remain separate. These results establish an advantage over the listed implementations and settings on the tested workloads. They cannot establish a world record.

## Evidence and verification

Google Compute Engine, 30 December 2026, Debian 13, Clang 19.1.7, CMake Release `-O3 -march=native`, Python 3.13.5, NumPy 2.6.0, OpenCV headless 5.1.0.95 with IPP on x86 and NEON on Arm. One n2-standard-8 Intel Cascade Lake, one n2d-standard-8 AMD Milan 7B13 and one t2a-standard-4 Ampere Altra Neoverse-N1 ran in the same zone. Each request used one CPU thread. OpenCL was disabled. No GPU or disk operations were timed.

| CPU | Backend | Times and errors | Comparisons | Raw held-out records | Reproduction |
|---|---|---|---|---|---|
| Intel Xeon | AVX2 + FMA | [summary](intel/summary.csv) | [pairs](intel/pairs.csv) | [test](intel/test.csv.gz) | [build](intel/settings.json) · [hashes](intel/sources.sha256) |
| AMD EPYC | AVX2 + FMA | [summary](amd/summary.csv) | [pairs](amd/pairs.csv) | [test](amd/test.csv.gz) | [build](amd/settings.json) · [hashes](amd/sources.sha256) |
| Arm Altra | AArch64 NEON | [summary](arm/summary.csv) | [pairs](arm/pairs.csv) | [test](arm/test.csv.gz) | [build](arm/settings.json) · [hashes](arm/sources.sha256) |

Each folder also contains calibration, one-worker and step measurements, sampled Blender checks and full-frame `validation.json` comparisons against a direct implementation of the area reconstruction. SIMD and portable builds differed by at most one level across 216 irregular in-place cases per host. The separate full-frame area checks also stayed within one level. The Blender samples were compared to the previously executable-validated AMD adapter. This is an indirect check on these new builds.

Each host recorded 1,890 calibration, 18,900 evaluation and 375 one-worker rows. Evaluation used three shuffled trials per row after warmup, for 56,700 timed calls per host. The [record definitions](../cpu-native#reading-the-records) still apply with `hb` for default, `throughput` for fast and `fitted` for the previous path. In the pair files, `plan` selects the denominator. All recorded fitted and high-quality OpenCV evaluation errors were checked against the previous runs for the corresponding CPU.

From the repository root, verify the raw measurements and chart with the standard library. Add `--bootstrap --check-sources` to the first command with NumPy installed to audit all intervals and source hashes at the measured revision.

```sh
python3 benchmarks/cpu/photos/dispatch/analyze.py
python3 benchmarks/cpu/photos/plot.py --dispatch
```
