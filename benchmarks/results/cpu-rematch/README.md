# HyperBlur vs ImageJ and CPU blur contenders

[Newer precision study](../cpu-precision) · [How to reproduce](../../cpu/photos/rematch) · [Native API](../../../native/cpu) · [Earlier fitted run](../cpu-contenders) · [Intel, AMD and Arm](../cpu-dispatch)

**A HyperBlur mode had the fastest qualifying median at all five strengths under the original aggregate quality rule.** Default led at σ16, 32 and 64. Fast led at σ48 and 96. Requiring every photo to match ImageJ's quality left one HyperBlur win at σ48.

Default beat every qualifying third-party library at all five strengths. On decoded pixels it was 24.50× to 63.26× faster than ImageJ and 2.46× to 6.65× faster than matched OpenCV. Compared with the earlier specialized AVX2 implementation on identical grids, default's advantage was much smaller at 1.029× to 1.104×. The two implementations produced byte-identical output on those grids.

This Intel Cascade Lake session establishes a result for these inputs, methods and settings. It cannot establish a world record.

![Default HyperBlur time comparisons with ImageJ, OpenCV and the specialized AVX2 filter](comparison.svg)

## Same 300 photos, same Intel CPU

Median milliseconds and RGB PSNR in dB for 1344 × 864 opaque images. A speed ratio divides the competitor's time by default HyperBlur's time on each photo, then takes the median of the 300 ratios. Values above 1 favor default. Brackets are 95% paired photo-bootstrap intervals. The win and match counts in this table compare default with ImageJ out of 300. OpenCV uses the matched padded float path with factors 4, 8, 8, 16 and 16. At σ48 the earlier q16 missed calibration because default was 0.524 dB ahead. The table uses the predeclared q8 control. Both settings are in the data.

| σ | Default ms / dB | ImageJ ms / dB | vs ImageJ [95% interval] | Default wins | Individual matches | OpenCV ms | vs OpenCV |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16 | 3.10 / 58.84 | 75.97 / 58.91 | 24.50× [24.41–24.58] | 300 | 297 | 7.64 | 2.46× |
| 32 | 1.24 / 58.80 | 62.55 / 58.91 | 50.33× [50.08–50.85] | 300 | 289 | 6.11 | 4.94× |
| 48 | 1.37 / 58.89 | 58.07 / 58.91 | 42.27× [41.93–42.64] | 300 | 300 | 6.22 | 4.55× |
| 64 | 0.88 / 58.77 | 56.09 / 58.91 | 63.26× [62.50–64.73] | 300 | 282 | 5.83 | 6.65× |
| 96 | 0.92 / 58.88 | 54.19 / 58.91 | 59.08× [58.35–60.05] | 300 | 299 | 5.89 | 6.42× |

ImageJ had higher median PSNR against the Gaussian reference at all five strengths. The median paired advantage ranged from 0.011 to 0.138 dB. Default and ImageJ passed the individual limits in 1,467 of 1,500 photo and strength combinations. At σ64, 18 photos missed those limits. Requiring zero recorded loss in PSNR, p99 and edge RMSE reduces the count of default wins against ImageJ to 9 of 1,500. A tolerance match leaves room for real differences.

The tighter ImageJ setting also passed the aggregate check at all five strengths. Its median PSNR ranged from 58.921 to 58.924 dB. The matched OpenCV paths were the fastest third-party methods that qualified, with all 300 photos within the individual limits against default at each strength.

## Does the quality rule change the winner?

The [original limits](../../cpu/photos/rematch#quality-and-ranking) compare two methods against the same Gaussian reference. Each must meet the width test. Their median paired PSNR gap must be within 0.5 dB, their 90th percentile absolute gap within 1.5 dB, and their median absolute differences in p99 error and edge RMSE within 0.25 byte. These aggregate checks apply separately to calibration and evaluation. The **every photo** columns additionally require the 0.5 dB and two 0.25-byte limits on **each** of the 30 calibration and 300 evaluation photos.

Each cell gives the method and its held-out median in ms. The first result column selects solely on calibration against default. The other columns show the fastest observed qualifying median for each stated target. These are exploratory rankings. AVX2 entries refer to the specialized fixed-size code. The library's optional mode appears as Fast. Identical mode duplicates at σ16, 32 and 64 count only once.

| σ | Calibration pick | Default target | ImageJ target | ImageJ every photo | Default every photo |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 | Default · 3.102 | Default · 3.102 | Default · 3.102 | AVX2 2×4 · 6.980 | Default · 3.102 |
| 32 | Default · 1.242 | Default · 1.242 | Default · 1.242 | AVX2 4×4 · 4.773 | Default · 1.242 |
| 48 | Fast · 0.882 | Fast · 0.882 | Fast · 0.882 | Default · 1.373 | Default · 1.373 |
| 64 | Default · 0.883 | Default · 0.883 | Default · 0.883 | AVX2 8×16 · 1.092 | Default · 0.883 |
| 96 | Fast · 0.817 | Fast · 0.817 | Fast · 0.817 | ImageJ · 54.189 | Default · 0.918 |

The calibration choices won again on the held-out medians under the aggregate rule. The winners stayed the same when allowing more accurate competitors under the directional test, and when using the previous fitted version as the quality target. Requiring an individual match with the **previous fitted version** on every photo favored default at all five strengths.

The stricter **ImageJ** target is a different test. At σ64, the finer 8 × 16 specialized filter matched ImageJ on all photos and finished in 1.092 ms. Default took 0.883 ms but missed on 18 evaluation photos. At σ96, just one evaluation photo disqualified default, leaving ImageJ itself fastest under this rule. The all-photo winners are observations on this sample. The calibration-only picks did not consistently satisfy that stronger test on evaluation.

### Optional fast mode

| σ | Fast ms | Fast dB | Fast vs default | Match default | Match ImageJ | Within 0.25 dB of ImageJ and error limits | Faster than ImageJ with no measured loss |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 48 | 0.882 | 58.48 | 1.556× [1.532–1.579] | 190 | 181 | 48 | 0 |
| 96 | 0.817 | 58.66 | 1.111× [1.091–1.129] | 282 | 274 | 146 | 0 |

At σ48 the specialized 16 × 16 filter took 0.925 ms, beating default on 297 photos while matching its individual quality limits on 190. At σ96 the specialized 16 × 32 filter took 0.838 ms and won 229 times with 282 individual matches. The optional fast mode uses these same grids. Counts above are out of 300. At σ16, 32 and 64 its settings are identical to default. The raw repetitions at those strengths serve as a timing control. Use default when matching the previous fitted filter on individual photos matters more than the aggregate ranking.

## What if the competing code produces the same pixels?

The [specialized AVX2 benchmark](../../cpu/photos/contenders/pyramid.cpp) introduced the area algorithm that the public library now uses. Its fixed-size implementation stores the reconstructed rows, while the general library streams two rows. Both ran side by side. The [separate full-frame check](photos.json.gz) compared all four bytes per pixel, both area modes, all 300 photos and all five strengths. It found **0 differing bytes in 3,000 frame comparisons** with the corresponding grids.

The ratio is specialized time divided by library time for that exact setting. Wins count the library's faster photos. The one-worker test uses 60 of the same photos, prebound calls and nine trials per method, with all other workers idle.

| σ | Mode | Grid | Library ms | Specialized ms | Main ratio [95% interval] | Wins / 300 | One-worker ratio [95% interval] | Wins / 60 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 16 | Default | 4 × 4 | 3.102 | 3.420 | 1.104× [1.098–1.108] | 295 | 1.092× [1.089–1.094] | 60 |
| 32 | Default | 8 × 8 | 1.242 | 1.347 | 1.089× [1.077–1.101] | 251 | 1.101× [1.096–1.113] | 60 |
| 48 | Default | 8 × 8 | 1.373 | 1.485 | 1.085× [1.073–1.099] | 254 | 1.104× [1.095–1.110] | 60 |
| 64 | Default | 16 × 16 | 0.883 | 0.910 | 1.029× [1.012–1.061] | 180 | 1.099× [1.093–1.103] | 60 |
| 96 | Default | 16 × 16 | 0.918 | 0.969 | 1.063× [1.037–1.075] | 198 | 1.086× [1.083–1.089] | 60 |
| 48 | Fast | 16 × 16 | 0.882 | 0.925 | 1.049× [1.029–1.062] | 199 | 1.074× [1.070–1.077] | 60 |
| 96 | Fast | 16 × 32 | 0.817 | 0.838 | 1.016× [1.000–1.032] | 168 | 1.072× [1.070–1.075] | 60 |

At σ64 the main run favored default on 180 of 300 photos, while the one-worker repeat favored it on all 60. The 15-photo one-worker control including all contenders gave 0.876 ms for default and 0.908 ms for specialized 16 × 16. At σ96 the fast-mode lead in the main run was particularly small. The lower bootstrap bound was 1.0002× before rounding. On identical grid duplicates at σ16, 32 and 64, timing ratios differed from 1 by up to 1.0%. The exact gain depends on workload and memory behavior.

## Every tested setting at σ64

Ratios use default HyperBlur as the denominator. The match column reports the two-sided aggregate test against default. The name `fast` in the raw data denotes libblur's Fast Gaussian. HyperBlur fast mode is `throughput`. See the [implementation key](../../cpu/photos/rematch#methods) for conversions and timing boundaries.

| Method | ms | dB | Step σ | p99 | Edge RMSE | Matches default | Ratio |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `area16x32` | 0.821 | 57.74 | 64.38 | 0.77 | 0.33 | no | 0.929× |
| `area32x32` | 0.847 | 56.68 | 64.38 | 0.94 | 0.39 | no | 0.961× |
| `throughput` | 0.875 | 58.77 | 64.18 | 0.55 | 0.30 | yes | 0.990× |
| `hb` | 0.883 | 58.77 | 64.18 | 0.55 | 0.30 | — | — |
| `area16x16` | 0.910 | 58.77 | 64.18 | 0.55 | 0.30 | yes | 1.029× |
| `area32x16` | 0.929 | 57.61 | 64.18 | 0.79 | 0.36 | no | 1.058× |
| `area8x16` | 1.092 | 58.84 | 64.18 | 0.53 | 0.29 | yes | 1.241× |
| `area16x8` | 1.244 | 58.85 | 64.18 | 0.53 | 0.29 | yes | 1.405× |
| `fitted` | 1.517 | 58.80 | 63.98 | 0.54 | 0.30 | yes | 1.709× |
| `area8x8` | 1.575 | 58.91 | 64.18 | 0.50 | 0.29 | yes | 1.798× |
| `m32` | 1.736 | 49.72 | 64.38 | 2.85 | 2.73 | no | 1.981× |
| `stack` | 2.614 | 50.09 | 64.18 | 2.26 | 0.76 | no | 3.028× |
| `fast` | 2.762 | 50.09 | 64.18 | 2.26 | 0.76 | no | 3.173× |
| `next` | 4.011 | 52.64 | 65.16 | 1.64 | 0.58 | no | 4.597× |
| `q16` | 5.828 | 58.74 | 64.18 | 0.56 | 0.30 | yes | 6.654× |
| `boxes` | 6.864 | 44.73 | 65.94 | 6.13 | 4.43 | no | 7.834× |
| `ff1` | 8.006 | 37.77 | 64.38 | 11.10 | 6.06 | no | 9.005× |
| `ff6` | 14.114 | 40.28 | 64.38 | 11.57 | 7.53 | no | 16.052× |
| `blender-native` | 26.912 | 58.80 | 63.98 | 0.54 | 0.30 | yes | 30.459× |
| `imagej` | 56.090 | 58.91 | 64.18 | 0.50 | 0.29 | yes | 63.263× |
| `imagej-tight` | 57.442 | 58.92 | 64.18 | 0.49 | 0.29 | yes | 65.053× |
| `vyv` | 153.929 | 55.76 | 64.18 | 1.04 | 0.39 | no | 174.071× |

At σ64 the 16 × 32 AVX2 setting finished in 0.821 ms but scored 57.74 dB. A matching width does not guarantee a matching Gaussian. At σ16 libblur Stack Blur took 1.985 ms at 51.04 dB versus 3.102 ms at 58.84 dB for default. The libblur, CImg and FFmpeg configurations all missed the aggregate quality limits against default at every tested strength.

## Evidence

- [Method medians and errors](summary.csv), [paired comparisons and intervals](pairs.csv), [winner sensitivity](rankings.csv) and [single-worker AVX2 comparisons](single.csv).
- [Calibration trials](cal.csv.gz), [evaluation trials](test.csv.gz), [15-photo one-worker control](solo.csv.gz), [60-photo AVX2 trials](duel.csv.gz), [width probes](edges.csv.gz) and [Blender probes](probes.json.gz).
- [Input manifest](../cpu-photos/manifest.csv), [full lineup](selection.json), [runtime, binary hashes and numerical checks](settings.json), [source hashes](sources.sha256).

The Google Compute Engine N2 standard VM had an Intel Cascade Lake Xeon at 2.80 GHz, 8 vCPUs, four physical guest cores and 32 GiB RAM. The build used Debian 13, Clang 19.1.7, Release with host-native SIMD, OpenJDK 21.0.13.1, Rust 1.92, FFmpeg 7.1.6, Python 3.13.5, NumPy 2.6.0 and OpenCV 5.1.0.95 with IPP. Four independent requests ran concurrently, each on one pinned CPU core. All methods were warmed up and their order was randomized within each repetition. The main evaluation produced 30,900 photo and method records with 92,700 timed calls.

The Gaussian reference uses double precision, clamped edges and five-sigma support at approximately 24,000 positions per photo, including the boundaries. Measurements exclude decoding, encoding and setup. The Java clock excludes JVM startup and bridge transfers. FFmpeg and CImg use prepared planes. Blender is its isolated CPU filter with byte conversions. Its samples were checked against the previous Intel adapter. The application was outside this timing.

All 20,400 held-out error records from the earlier contender study and 9,300 decoded records from the Intel dispatch study were reproduced to five decimals. The HyperBlur, Blender, normalization, ImageJ, libblur and specialized AVX2 binary hashes agree with their respective earlier builds. The recursive adapter binary hash differed despite matching source and recorded errors. The numerical control for all 27 specialized grids found a maximum absolute difference of one level against direct area reconstruction. A separate NumPy check recomputed the timing ratios, quality tests and win counts for all 944 pair records.

In [pairs.csv](pairs.csv), `reference` is the denominator, `name` the challenger and `speed` the paired ratio. `faster` counts wins by the denominator. `both_strict` and `both_atleast` require both splits to pass the two-sided and directional tests respectively. `strict_images` counts individual matches. `rival_faster_no_loss` requires the challenger to be faster and at least as close on all three quality measures for that photo. The remaining [record definitions](../cpu-contenders#evidence-and-interpretation) follow the earlier study. No timing comparisons use old elapsed times.

Verification checks trial medians, pinned cores, exact image pairing, controls and reported tables. The optional bootstrap step recomputes all intervals and checks the measured source hashes.

```sh
python3 benchmarks/cpu/photos/rematch/results.py
python3 benchmarks/cpu/photos/rematch/chart.py
python3 benchmarks/cpu/photos/rematch/results.py --bootstrap --check-sources
```
