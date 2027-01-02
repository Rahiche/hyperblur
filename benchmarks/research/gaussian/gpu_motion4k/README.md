# Metal Gaussian approximation for moving 4K textures

**For smooth motion at σ64 I would use `splatTwo_rt`.** On this 10-core Apple M3 its median GPU duration was 0.6255 ms per freshly prepared 3840 × 2160 frame. Apple MPS took 1.246 ms and full-coverage Weave Live took 0.545 ms. The extra 0.080 ms over Weave reduced the largest tracked change in stripe error from four codes to one. The speed gain over MPS held when every filter wrote to the same shader-writable destination. Weave remained faster.

The [measured tables](results/report.txt), [matched output check](results/extra.txt), [σ32 follow-up](results/fine.txt), [verification](results/verify.txt) and [environment and input hashes](results/environment.txt) accompany the [Metal kernels](blur.metal) and [native runner](run.mm). This is a lab experiment. The CPU viewer preference does not establish a GPU preference.

## Full texture to full texture

All values below are milliseconds except encode time in microseconds. Each row includes reduction, filtering and expansion into a fresh full-size RGBA8 result. GPU is command buffer start to end. Wall covers creation of the command buffer through synchronous completion, including encoding. The last column amortizes a separate four-frame workload.

| 4K σ64 method | GPU | GPU p95 | Encode µs | Wall | GPU per frame in batch |
|---|---:|---:|---:|---:|---:|
| Fitted bit reversal, render output | 0.527 | 1.738 | 55 | 0.988 | 0.348 |
| Weave Live, direct clamp | 0.545 | 2.022 | 51 | 1.041 | 0.359 |
| Weave architecture, zero pan | 0.557 | 1.585 | 53 | 1.036 | 0.369 |
| 2×2 averages, `splat32_rt` | 0.568 | 2.031 | 54 | 1.056 | 0.379 |
| Fitted dense, render output | 0.575 | 1.657 | 51 | 1.085 | 0.363 |
| **Alternating pairs, `splatTwo_rt`** | **0.625** | **2.071** | **59** | **1.118** | **0.388** |
| Four-pixel gather, `splatQuad_rt` | 0.768 | 2.910 | 59 | 1.245 | 0.428 |
| Tent cascade, `t4_rt` | 0.922 | 2.922 | 62 | 1.437 | 0.587 |
| Weave architecture, eight SIMD groups on tile | 0.986 | 3.721 | 73 | 1.602 | 0.516 |
| Weave weighted tile reconstruction | 1.161 | 5.077 | 80 | 1.713 | 0.637 |
| Apple MPS, clamp | 1.246 | 5.287 | 131 | 1.762 | 0.880 |

* The alternating version ran in 625.5, 622.2 and 626.1 µs across the three launches. The rounded ratio of GPU medians is 1.99× against MPS. Alternating pairs won 47 of 48 matched six-frame blocks against MPS, 48 against the weighted tile path and 10 against direct Weave. The 2×2 version won 48 against MPS and 14 against direct Weave. Neither beat optimized Weave consistently. The sparse speed leader failed moving-mask tests.
* Output usage matters. Methods ending in `_rt` render to a private, shader-readable color attachment. MPS needs a writable texture. In [three additional launches](results/extra.txt), rendering into the **same** read/write/render attachment as MPS took 0.720 ms for alternating pairs, 0.662 ms for 2×2, 0.636 ms for Weave and 1.234 ms for MPS. This leaves a 1.71× GPU ratio for alternating pairs. In the main run direct compute expansion (`_cs`) took 0.690 ms with a 1.088 ms wall median for alternating pairs. Weave compute took 0.621 and 0.998 ms respectively. The best choice can differ for one-shot latency.
* A separate staging-buffer upload took 0.552 ms on GPU and 0.909 ms wall. Download from the render output took 0.544 and 0.871 ms, and from shader-writable output 0.748 and 1.091 ms. These blits use shared memory containing image data. Transfer rows have no encoding measurement and use zero placeholders. Filesystem reads, conversion, memory allocation, initial pipeline compilation, display and CPU postprocessing are outside the filter timings.

## Accuracy and shimmer

The [independent reference](quality.py) runs a separable, normalized, discrete Gaussian in float64 by FFT with replicated source edges and a 5σ cutoff. It stores the result as float32. A direct spatial Gaussian matched that result at float32 precision on an odd-sized random input at all four widths. The experiments operate on opaque SDR bytes in encoded RGB. PSNR uses the floating result. Error columns compare to the nearest 8-bit reference and show RGB channel units out of 255.

| 4K σ64 | Minimum PSNR dB | Mean photo RMS | Peak photo error | Peak border error | Peak stripe error | Peak tracked stripe change |
|---|---:|---:|---:|---:|---:|---:|
| MPS | 55.32 | 0.447 | 1 | 1 | 1 | 1 |
| Weave Live | 52.74 | 0.553 | 4 | 3 | 13 | 4 |
| Weighted tile | 56.36 | 0.431 | 3 | 2 | 2 | 3 |
| 2×2 averages | 58.71 | 0.193 | 1 | 1 | 1 | 2 |
| Alternating pairs | 58.71 | 0.193 | 1 | 1 | 1 | 1 |
| Four-pixel gather | 58.71 | 0.193 | 1 | 1 | 1 | 1 |
| Tent cascade | 58.83 | 0.142 | 1 | 1 | 1 | 1 |

[Six full photos](results/final/stills-64-3840-2160.csv) include library, neon, skyline, duck, peaks and Kyoto. The border band is σ pixels wide. Alternating pairs reproduced a 164-pixel 10–90% transition across all 32 step alignments, as did MPS. Weave measured 162–167. The 50% crossing was unshifted. [Step, thin-line and edge-only checks](results/final/edges-64.csv) include a bright single column touching each outside edge, which would expose black padding or replication of the first tile mean.

* [Stripes](results/final/stripes-64-33.csv) cover periods 2, 4, 8, 16, 32 and 64 in both directions, 33 integer positions each. Tests include one-pixel phase reversals, sine beats and reversed square gratings. The main stripe sweep uses 2048 × 96 textures and their transpose. A [separate 4K check](results/verify.txt) repeats the 32-pixel square reversal in the viewer. Weave reached 13 codes of error there and alternating pairs reached one.
* [Two-dimensional patterns](results/final/patterns-64-33.csv) cover checks, diagonal bars, phase-reversed detail and exact sampling masks. [Quarter-pixel motion](results/final/fractional-64-65.csv) interpolates a fine pattern before input quantization, with a separate reference for each of the four phases. Both proposed full-coverage paths stayed within one code per step in these tests.
* [Photo pans](results/final/pan-64-33-library-neon-skyline.csv) render 33 full 4K frames per scene, tracking the same 1280 × 720 interior region in library, neon and skyline. For alternating pairs the maximum per-frame RMS was 0.241. The worst pixel error and change were both one code. The maximum RMS of changes in 8 × 8 patch means was 0.043 versus 0.257 for Weave. Each channel is checked separately.
* Motion metrics subtract the reference before differencing consecutive aligned frames. For integer pans the same world pixels are tracked away from the 5σ boundary. For fractional pans the window follows the integer part of the translation. These are diagnostics, with no general visibility threshold. A [separate σ32–96 sweep](results/final/width-32-65.csv) on a 768 × 512 photo crop saw a two-code maximum change for the fixed 32-pixel grid and one code after 8 × 8 averaging. The sweep did not switch grids mid-animation.

## Width and resolution

| Input | σ | Selected GPU ms | MPS ms | Weave Live ms | Selected method |
|---|---:|---:|---:|---:|---|
| 3840 × 2160 | 32 | 0.797 | 1.299 | — | Three samples, 16px grid |
| 3840 × 2160 | 48 | 0.628 | 1.270 | 0.536 | Alternating pairs |
| 3840 × 2160 | 64 | 0.625 | 1.246 | 0.545 | Alternating pairs |
| 3840 × 2160 | 96 | 0.626 | 1.255 | — | Alternating pairs |
| 1920 × 1080 | 64 | 0.342 | 0.599 | 0.292 | Alternating pairs |
| 1280 × 720 | 64 | 0.206 | 0.323 | 0.163 | Alternating pairs |

Weave Live supports σ48–64. At σ48 the native version uses its Dart moment fit. At σ32 the original alternating 32px grid reached three codes on photos and four on stripes. The [16px follow-up](results/fine.txt) took 0.797 ms for `splat16Three_rt`, stayed within one code on the photos, stripes and moving 2D tests and gave an 82px step. Its first launch was much slower across most methods. The three GPU medians were 1.418, 0.797 and 0.743 ms. With two reads the same grid had a two-code change on the pattern aligned with the alternating directions. At σ48 and σ96 the 32px alternating method reached one code on the six full photos. Two [odd-size photos](results/final/stills-64-1919-1079-library-duck.csv) at 1919 × 1079 also stayed within one code at σ64.

## How the experiment works

1. One SIMD group visits a 32 × 32 tile. The fast version uses a single bilinear mean per disjoint 2 × 2 footprint. Alternating pairs sample its two columns or two rows, changing direction on a checkerboard of footprints. Their sum preserves the footprint mean. Their difference estimates the local first moment along the sampled axis, doubled to compensate for the skipped direction. This choice is exact for the tile mean, approximate for the moments. It omits the mixed term inside each 2 × 2. The three-read variant resolves both first moments. The gather control recovers all four RGB pixels and assumes opaque alpha.
2. Compute four partial corner sums from the mean, horizontal, vertical and mixed moments, then write them next to one another in RGBA16Float. A single bilinear read at each shared boundary joins the four adjacent tiles. A guard tile on each side replicates the original edge pixels. All source pixels contribute without a history buffer.
3. Two separable passes evaluate a residual Gaussian at 16px spacing. Pair adjacent taps via hardware interpolation. The width heuristic subtracts (2N² + 4 + 2U²)/12 from σ² for grid pitch N and reconstruction pitch U. The measured step widths check its effect. A full-screen triangle expands the resulting half-float grid to the output with a single filtered sample per pixel. The finer variant uses N = 16 and U = 8.

**Controls.** The runner imports the [Metal phase study](../../../metal/phase_study.metal), [architecture kernels](../../../weave/architecture/tiles.metal) and [Impeller experiments](../../../weave/impeller/pass.metal) directly. The fitted methods retain the earlier RGBA8 fields, matched weights and half-float fitted knots. Their render-output variants replace the final compute write with an equivalent render pass. `live_rt` uses the [Weave Live](../../../weave/LIVE.md) base-level full-coverage algorithm, distributing its samples across 32 lanes with a guard offset for unpadded input, then the original corner filter and expansion. `inline_rt` uses the original direct-pan implementation with shift zero. `tile_rt` and `weighted_rt` load the existing texture into a memoryless render pass to feed the actual tile kernels. A producer that owns the render pass could avoid that load. No method inherits free mipmaps. These numbers do not estimate a Flutter frame or the earlier grid-only handoff.

**Controls that failed.** Fitted joint and reverse sampling both reached a 128-code change on their masks. The adaptive quarter-coverage experiment checked local contrast before deciding to read all pixels. Its selected 8 × 8 blocks can all agree while hiding strong structure in the other blocks. A one-pixel pan revealed a 191-code jump. An extra diagonal probe still jumped 167 on a mask covering those probes. The [exploratory logs](results/pilots) include these attempts, group layouts, guard fixes, a fused pass, precision choices and cascades. In particular, `groups.csv` contains a displaced `g16x_cs` corrected before `splat.csv`, and `adapt_before_fix.csv` predates correction of an alpha error. Use [final](results/final), [extra](results/extra) and [fine](results/fine) for comparisons.

**Prior work.** The lab builds on the repository's [weighted Weave reconstruction](../../../weave/RECONSTRUCTION.md) and [CPU cascade](../motion4k/cascade.cpp). Variance correction around downsampling and expansion is established in [ImageJ's GaussianBlur](https://imagej.net/ij/developer/source/ij/plugin/filter/GaussianBlur.java.html). Combining adjacent taps with filtered reads is described in [Intel's GPU blur study](https://www.intel.com/content/www/us/en/developer/articles/technical/an-investigation-of-fast-real-time-gpu-based-image-blur-algorithms.html). The contribution measured here is an implementation tradeoff on this GPU.

## Measurement details

[Study driver](study.py) · [Timing records](results/final) · [Quality code](quality.py) · [Motion checks](motion.py) · [Summary and pairing checks](summarize.py)

* Each launch preallocates the textures and pipelines. For each pose it shuffles the methods. Before every single submission it copies a wrap-shifted photo into a private input texture using a separate command buffer, waits, and records that preparation cost. Each method gets identical input for that pose. The blur clamps to the new viewport. Output and scratch allocations are reused, with full results rewritten every time. Warmups and all outliers are present in the CSVs.
* The main 4K σ64 comparison uses 18 warmups then 96 measured inputs per method in each of three independent processes. Other single runs use 18 and 60. The batch comparison uses 12 warmups and 48 measured batches in each of three launches. Four different textures are prepared before each batch round, shared across methods, with four complete passes into a reused output per command buffer. Durations are divided by four. GPU times come from Metal timestamps. Encoding and completion use the host monotonic clock.
* The tables report medians of launch medians and medians of nearest-rank launch p95s. A block win compares medians for the same six consecutive observations. This keeps all six photos together for individual submissions. The [CPU log](results/final/load.log) records total and largest process CPU percentages before and during runs. The runner waits before launch if either exceeds its threshold. The highest observed single-process load in the primary study was 56.1%. Thermal state was nominal. The machine was on battery with the desktop active. Large timing tails and slower individual launches are included. Short bursts of competing work and clock changes remain possible.
* Only one M3 was tested. Results cover opaque RGBA8, encoded space and the listed sizes, widths and patterns. No claim extends to transparency, linear light, HDR, energy, display frame rates or other GPUs. Smoothness is assessed numerically and via saved captures. No new human preference data were collected.

## Run locally

From this directory, use Xcode with Metal tools and Python with NumPy, SciPy and Pillow. The default inputs are the six read-only 3840 × 2160 RGBA files in the original local scratch directory. An alternate directory can be supplied as `A`. The runner imports sibling lab sources in this checkout.

```sh
export P=${HYPERBLUR_ROOT}/build/blur-lab/bin/python
export A=/tmp/hb64da-speed/authors
export D="$(mktemp -d /tmp/hb-motion-gpu.XXXXXX)"
export PYTHONDONTWRITEBYTECODE=1
./build.sh
"$D/run" time 3840 2160 64 mps,live_rt,splat32_rt,splatTwo_rt 3049 18 96 \
  "$A"/{library,neon,skyline,duck,peaks,kyoto}.rgba > "$D/quick.csv"
"$P" brief.py "$D/quick.csv"
"$P" render.py /tmp/hb64da-speed/shared/gallery/london.jpg "$D/london.png" --sigma 64
```

[Render a single file](render.py) with the alternating version at σ48 and above, or the three-read fine version below 48. This is a still-image default. For animated widths, pin a method with `--method` to avoid introducing a grid switch. Use `--method mps` for the system control.

```sh
# Run all final measurements into the separate D directory.
./replay.sh
# Check archived tables without running Metal or loading the original images.
python3 -B summarize.py
OUT=results/extra python3 -B summarize.py extra
OUT=results/fine python3 -B summarize.py fine
```

The replay builds the [viewer template](index.html) with local PNGs in `$D/viewer/index.html`. Open that generated copy for three photographic pans and a stripe reversal. The selector switches between the two primary candidates, the gather control, Weave and MPS. The viewer reports whether the 960 × 512 crop fits at native scale. [Verification](verify.py) checks every saved photographic crop against a fresh render and checks the FFT, repeated inputs, constant colors and a 4K stripe sequence. The viewer runs from local files without a server.
