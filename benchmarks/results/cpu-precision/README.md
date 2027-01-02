# HyperBlur Precise vs ImageJ on 300 photos

[Use the native library](../../../native/cpu) · [Protocol and reproduction](../../cpu/photos/precision) · [Prior three-mode comparison](../cpu-rematch)

**HyperBlur Precise was the fastest qualifying method at all five strengths.** It passed **1,500 of 1,500** photo and strength comparisons against standard ImageJ, and **1,500 of 1,500** against tighter ImageJ. The same result held when we checked every RGB value in every frame and added maximum error as a fourth condition.

The strict test requires at least ImageJ's PSNR, no higher p99 absolute error and no higher boundary RMSE **on each photo**, with zero tolerance. All scores use a common unrounded Gaussian reference. In the final lineup, only Precise and the two ImageJ settings cleared the standard ImageJ bar on both calibration and evaluation. Only Precise and tighter ImageJ cleared the tighter bar.

Precise costs **4.1× to 14.7×** as much time as HyperBlur's default mode on these photos. Default met this strict standard in 9 of 1,500 comparisons. The choice matters if your application can tolerate small differences.

![Single-thread time and per-photo quality against standard ImageJ](comparison.svg)

## Single-thread latency

Milliseconds are medians on 300 evaluation photos at each σ. Ratios are the medians of the 300 paired ratios of ImageJ time to Precise time. Brackets show 95% paired photo-bootstrap intervals. The win columns count photos on which Precise had a lower median time across three trials.

| σ in pixels | Precise ms | ImageJ ms | vs ImageJ [95% interval] | Wins | Tight ms | vs tight [95% interval] | Wins |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | 15.02 | 102.05 | 6.79× [6.76–6.81] | 300 | 108.49 | 7.20× [7.16–7.22] | 300 |
| 32 | 13.67 | 98.90 | 7.15× [7.11–7.22] | 300 | 102.49 | 7.43× [7.38–7.50] | 300 |
| 48 | 12.80 | 93.40 | 7.26× [7.20–7.36] | 300 | 96.07 | 7.47× [7.41–7.57] | 300 |
| 64 | 13.47 | 90.59 | 6.70× [6.65–6.77] | 300 | 92.82 | 6.87× [6.81–6.93] | 300 |
| 96 | 16.26 | 88.19 | 5.40× [5.35–5.45] | 300 | 89.77 | 5.51× [5.46–5.56] | 300 |

Standard ImageJ uses accuracy 0.002 and tight uses 0.0002. Calibration alone selected Precise at every strength under either zero-loss target. On the 15-photo single-worker control, the corresponding speedups over standard ImageJ were 7.05× at σ16 and 5.69× at σ64. The main run used four concurrent workers. Confidence intervals describe variation across photos on this host.

## Every-pixel check

The table shows **full-frame** median PSNR in dB. Peak is the single largest Precise channel error in byte units across the 300 photos. The pass columns count images meeting all three strict conditions and then all four with the added maximum-error check.

| σ | Precise dB | ImageJ dB | Tight dB | Peak | Pass ImageJ | Pass tight | With peak vs ImageJ | With peak vs tight |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | 58.92315 | 58.91011 | 58.92313 | 0.500071 | 300 | 300 | 300 | 300 |
| 32 | 58.92242 | 58.90812 | 58.92240 | 0.500076 | 300 | 300 | 300 | 300 |
| 48 | 58.92254 | 58.90778 | 58.92252 | 0.500077 | 300 | 300 | 300 | 300 |
| 64 | 58.92351 | 58.90808 | 58.92347 | 0.500077 | 300 | 300 | 300 | 300 |
| 96 | 58.92318 | 58.90868 | 58.92315 | 0.500106 | 300 | 300 | 300 | 300 |

Precise had strictly higher PSNR and lower maximum error on all 1,500 frames against **both** settings. Against tighter ImageJ, p99 tied on 1,499 frames and improved on one. Boundary RMSE tied on 25 frames and improved on 1,475. The median paired PSNR gains were 0.01370 dB over ImageJ and just 0.000022 dB over tight. The gain over tight is tiny. This study did not test whether people can see it.

**How close to rounding the ideal Gaussian?** The replay covered 5,225,472,000 RGB channel values per method. Values more than 0.5 byte from the reference numbered 61,796 for Precise, 2,611,904 for tight and 65,181,604 for standard ImageJ. Precise was within half a byte on **99.9988%** of the values. The largest error was 0.500106 byte. A pass on every photo still allows individual pixels to differ.

The full-frame spectral reference agreed with direct FP64 convolution within 9.1 × 10⁻¹³ byte at all sampled locations. Replaying the three filters reproduced all their original sampled scores. The worst width deviation for Precise was under 1% on the two-axis step probes.

## When speed matters more than exact score matching

This table changes only the eligibility rule against **standard ImageJ**. It uses the common sampled reference for all contenders. Each entry shows the winner and median milliseconds at that strength. The last column ignores quality and width. All 30 calibration photos and all 300 evaluation photos count toward the individual tests.

| σ | Zero loss per photo | Earlier tolerance per photo | Earlier aggregate rule | Time alone |
|---:|---|---|---|---|
| 16 | Precise · 15.02 | AVX2 2×4 · 9.20 | Default · 3.67 | AVX2 8×8 · 1.62 |
| 32 | Precise · 13.67 | AVX2 4×4 · 5.88 | Default · 1.56 | AVX2 16×16 · 1.11 |
| 48 | Precise · 12.80 | Default · 1.70 | Fast · 1.06 | Fast · 1.06 |
| 64 | Precise · 13.47 | AVX2 8×16 · 1.35 | Default · 1.06 | AVX2 16×32 · 0.99 |
| 96 | Precise · 16.26 | Precise · 16.26 | Fast · 0.99 | Fast · 0.99 |

The [earlier individual rule](../../cpu/photos/precision#quality-tests) allows 0.5 dB in PSNR and 0.25 byte each in p99 and boundary RMSE, alongside the aggregate and width checks. The AVX2 entries use the specialized fixed-size implementation. At σ64 the tuned OpenCV q16 path took 6.64 ms and scored 58.74 dB on the sampled reference. Precise took 13.47 ms and scored 58.92 dB. None of the OpenCV configurations met the zero-loss requirement on every photo.

## What the boundary refinement changed

An initial eight-knot implementation already passed every sampled comparison with standard ImageJ. Against tight it passed 1,495 of 1,500. The five losses were all in boundary RMSE. The final mode rechecks near-half-byte cases on the clamped perimeter with a direct FP64 calculation. It removed those losses. At σ64 the two versions took 8.71 and 13.47 ms, at σ96 they took 8.50 and 16.26 ms. The two passes ran consecutively on the same VM, so their timing difference also includes any change in host load. Only the final pass contributed to the rankings. For a standard-ImageJ-only target, the initial experimental build was faster at every strength. The public Precise mode prioritizes matching the tighter setting too.

[Before and after](initial/comparison.csv) · [Initial three-method subset](initial/test.csv.gz) · [Initial source hashes](initial/sources.sha256) · [Initial settings](initial/settings.json)

## What was measured

The final run used one Google Compute Engine n2-standard-8 with an Intel Xeon Cascade Lake at 2.80 GHz, Debian 13 and Clang 19.1.7. The Release C API selected AVX2 and FMA. Each blur used one CPU thread. Four workers processed independent photos on separate physical cores. The inputs were the same 1344 × 864 opaque decoded pixels from the [DIV2K manifest](../cpu-photos/manifest.csv). The first 30 images were reserved for calibration. Only the following 300 count in the headline results. The corpus has appeared in earlier studies, so independent replication on new photos would be valuable.

Every earlier competitor returned for this session. The set included ImageJ 1.54p on OpenJDK 21, OpenCV 5.1 with IPP, the pinned Blender 5.4 Fast Gaussian CPU code in a serial adapter, 27 specialized AVX2 grid settings, CImg 3.5.5, FFmpeg 7.1.6 and four libblur 0.24.5 modes. See the [adapters and timing boundaries](../../cpu/photos/contenders#implementations-and-timing-boundaries). The reported times exclude image codecs, plan creation, application startup and quality checks. ImageJ's color conversions and the Blender adapter's conversions are timed. Some competitors get prearranged input planes or free in-place restoration.

The common ranking uses the same sampled FP64 Gaussian as earlier studies, with higher precision retained in the reported scores. Every image is included. The separate all-pixel pass checks Precise and both ImageJ settings. The direct and spectral references use the same discrete five-sigma truncation, replicated edges and byte-value color space.

## Evidence

- [Reproduction and checks](../../cpu/photos/precision) · [Source hashes](sources.sha256) · [Run settings and binary hashes](settings.json) · [Frozen methods](selection.json)
- [All method summaries](summary.csv) · [Paired ratios and confidence intervals](pairs.csv) · [Zero-loss counts and margins](quality.csv) · [Rankings and calibration picks](rankings.csv)
- [All-pixel scores](full-summary.csv) · [All-pixel comparisons](full-quality.csv) · [All-pixel raw data](full.csv.gz)
- [Calibration](cal.csv.gz) · [Evaluation](test.csv.gz) · [Single-worker control](solo.csv.gz) · [Step widths](edges.csv.gz) · [Blender probes](probes.json.gz)

These measurements support a result for specific CPU implementations, input types and blur strengths. They do not establish a world speed record, exact Gaussian output, or performance on GPUs, JPEG pipelines, HDR, transparent images or other architectures.
