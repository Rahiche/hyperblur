# Large CPU blurs with a motion check

**The prototype reached roughly Default's 4K latency while reproducing the frames that one viewer judged equal to a Gaussian.** At σ64 on an Apple M3, it took 1.72 and 1.85 ms per frame across two launches using up to four CPU tasks. Default took 1.76 and 1.68 ms and won the second run. The stronger evidence is a repeatable speedup over the previous finer grid and over the libass control. These observations apply only to the tested scenes and observer.

[Measured tables](results/record.txt) · [Blind responses](results/viewer.csv) · [Player verification](results/player.txt) · [Renderer](render.py) · [Reproduction](replay.sh) · [Raw logs](results/)

## What reached the viewer

Three separate 64-frame 1-pixel pans ran through the full 3840 × 2160 CPU blur. A browser played synchronized lossless 1280 × 720 center windows at one image pixel per physical display pixel. Labels were hidden until the decision and sides randomized. Library, Fine lines and London all tied the independent Gaussian. That is one viewer, three windows, a single width and one direction of motion. The previous smaller σ32 clips exposed two preferences for the reference over Default. Those trials do not establish a preference over Default at σ64. There was no direct human 4K comparison to libass or the Smooth variant. The player is precomputed.

I verified the optimized four-task build against every displayed candidate crop, and repeated the check for Smooth. All 384 windows and six full first frames matched their respective originals byte for byte. [Verifier](check_player.py) and [observations](results/clips.csv). In the player, comparison 01 is the judged version, 02 uses 2-pixel cells, 03 is the previous finer grid, 04 is Default and 05 is Smooth. The opposite side is always the Gaussian.

## Timing

Time in ms, median in each of two launches. Each 4-task number uses 60 timed calls per launch, each 1-task number below uses 36. The [table generator](record.py) includes p95 and maxima, compares paired output hashes, and records ablations. The [first](results/last_84267.csv) and [second](results/last_50137.csv) four-task logs use the same randomized comparison protocol. GCD schedules up to four tasks per parallel stage. No core affinity or guarantee of four physical cores.

| Method | 4K σ64 up to 4 tasks | 4K σ64 one task | 1080p σ32 up to 4 tasks |
|---|---:|---:|---:|
| Default | 1.762 / 1.675 | 3.347 / 3.234 | 0.649 / 0.712 |
| Judged pixels, streamed | 1.718 / 1.848 | 3.921 / 4.113 | 0.466 / 0.488 |
| Smooth, streamed | 1.927 / 2.083 | 4.518 / 5.019 | 0.564 / 0.519 |
| Previous finer grid | 6.418 / 6.669 | 16.371 / 16.261¹ | 0.947 / 0.991 |
| libass 0.17.4, optimized wrapper | 12.140 / 12.420 | 17.291 / 17.480 | 2.394 / 2.558 |

¹ Finer-grid single-task figures come from the 60-call ablation launches. Optimized libass uses native transparent exterior, which is advantageous for runtime and different at the border. Its author implementation is unchanged. [assplanes.c](assplanes.c) calls its internal NEON subtitle bitmap routine and adds local vectorized RGBA split, three independent channel blurs and reassembly. These are benchmark adapters, outside the public subtitle API. The older adapter took 26.42 / 26.32 ms serially. Faster handling removes about 9 ms of overhead. Digests agree. The [parallel Area control](fair.cpp) uses the original grid, taps, reduction and output kernels with the same band schedule. The 4K paired ratio across 6 photos × 2 launches was 3.56× median versus the previous finer grid and 6.54× versus the optimized libass adapter. Default was faster on one thread.

The judged path's four-task 4K p95 was 2.66 / 2.65 ms, maximum 3.08 / 3.05. Other trials had occasional stalls, including 63.83 ms on the earlier single-task Cascade schedule. No guaranteed frame rate follows. Samples were collected on a working computer. Treat small differences, especially against Default and the row-only variant, as unresolved.

Apple M3, macOS 26.3, Apple Clang 17, ARM NEON. Full-size opaque RGBA8 input to a separate full-size RGBA8 buffer, including per-call allocation, planning, CPU work, synchronization and release. No reuse of output, intermediate results or kernel plans between frames. Excludes decoding, source preparation, hashing and display. Two warmups per scene/size, method order shuffled each visit, distinct 3-pixel cyclic shifts. Digests computed after each call. Six unscaled center crops from [gallery](../shared_pass/gallery.py) and [extra](../shared_pass/extra.py). These were outside the initial pilot but used in earlier research. 1080p uses a central crop. Source rotation wraps a seam into the frame for timing only.

### Consecutive changing frames

Two [sweeps](continuous.py) cover 2 photos × 120 fresh 4K frames per method per run. The input moves two pixels per frame as σ follows a cosine from 24 to 96 and back. Frames are generated and checked outside each timed blur call. The staged implementation verifies a moving strip every frame and full outputs every fifteenth frame. These extra runs took place during normal workstation activity, including a separate GPU project. They are a latency stress check and not a controlled throughput benchmark.

| Up to 4 tasks | Median ms | p95 ms | Max ms | Calls over 16.67 ms |
|---|---:|---:|---:|---:|
| Judged pixels | 1.704 / 2.049 | 2.699 / 3.046 | 3.033 / 4.821 | 0 of 480 |
| Smooth | 2.026 / 2.248 | 3.083 / 3.193 | 26.139 / 61.644 | 2 of 480 |

The two long Smooth calls occurred on different scenes and widths. A [randomized recheck](results/tails.csv) repeats each slow input and a control 40 times per method. The 61.6 ms Station case peaked at 4.45 ms on retest. The Stream case hit 17.13 ms once with 6.87 ms process time. An ordinary Area 8/8 comparison also spiked to 50 ms. This is compatible with scheduling delays, but the cause is unresolved. The measured spikes rule out a hard latency guarantee. [Run A](results/continuous.csv) and [run B](results/second_sweep.csv).

## What changed

* The previous fine path applied long filters directly from a grid of exact 4 × 4 means. [Cascade](cascade.cpp) immediately combines adjacent cells using the normalized third convolution power of a 4-wide box. After decimation to step 16 this leaves far less work in the long Gaussian. Adjust the variance for analysis and linear reconstruction. Use a 4.25σ cutoff and replicated source edges with guard cells.
* Evaluate the long filters at spacing 16 and recover the spacing-8 knots by [six-tap quarter-phase interpolation](refine.h). Two Q7 rows feed the existing NEON output. Serial ablations at 4K went from 16.37 to 4.80 ms with the early reduction alone, then 3.86 with both. Coarse evaluation plus interpolation alone took 9.88. Simply taking the previous grid to spacing 16 took 9.10. Using wider 8-pixel input blocks got closer in speed but increased the aliasing measured on synthetic gratings.
* [Streaming](fused.h) calculates one interior stencil per call, folds the boundaries, and constructs each fine row inside the output band. [A ten-row circular buffer](ring.h) removes the full intermediate between horizontal and vertical reduction. At four tasks the staged schedule took 2.09 / 2.12 ms, streamed output alone 1.86 / 1.78 and both 1.72 / 1.85. The incremental ring benefit varied. A dedicated eight-row NEON blend failed to give a convincing gain. The independent [pilot logs](results/stripe.csv) include an exploratory 1920 × 1088 case, excluded from 1080p claims.
* [Smooth](tent.h) distributes source pixels between adjacent centers using weights that preserve position. This addresses the moving stripe failure of fixed box means. For extreme borders the guard approximation is retained. Smooth increases arithmetic and slightly increases average still-image error at σ64.

## Quality and falsification

A separate FP64 FFT Gaussian uses replicated boundaries and 5σ support. Six full photos at σ32, 64 and 96 differed by at most one RGB code with both recommended paths. At σ64 mean per-photo RGB RMS was 0.0755 for the judged version and 0.0773 for Smooth. The 10–90% step width over 32 alignments gave effective σ63.985 for both, also for the finer grid. Native libass's transparent exterior explains large full-image border errors. Replicating 384 pixels around the frame reduced its σ64 peak to one. Compare [full and interior errors](results/photos.csv), [Smooth](results/tent_photos.csv), and [step results](results/steps.csv).

[Stress tests](stress.py) track the signed luma residual relative to the Gaussian. A motion peak is the largest absolute frame-to-frame change after averaging the residual over the same 8 × 8 patch of the moving world, in 8-bit levels. For 1D gratings use the equivalent eight samples along the varying axis at a fixed cross-section. This is a diagnostic with no claimed visibility threshold.

| Test | Judged version | Smooth | Previous finer grid |
|---|---:|---:|---:|
| Library / Fine lines / London, 4K windows | 0.190 / 0.625 / 0.102 | 0.101 / 0.101 / 0.067 | 0.190 / 0.625 / 0.102 |
| Gratings, σ32 / 64 / 96 | 4.875 / 2.375 / 1.750 | 0.375 / 0.125 / 0.125 | 4.875 / 2.375 / 1.750 |
| Varying σ24 to 64 on two stationary crops | 0.503 | 0.369 | 0.468 |

Gratings alternate near the sampling frequency or reverse contrast halfway through a stripe train. Periods 2, 4, 8 and 16, both axes and 17 phases. A direct 1D FP64 reference avoids FFT size restrictions. [Padded libass](results/ass_patterns.csv) peaked at 0.5 on this set. The [width sweep](results/width.csv) uses separate SciPy FP64 FFTs with replicated borders. A motion preference cannot be inferred from these scores alone. A first version of the circular buffer extended the triangular guard differently. An equality check caught it, and the final code reproduces the original guard. A scratch sizing error for heights requiring padding was fixed before the final trials. Earlier affected logs are excluded. [ASan and UBSan](results/sanitized.txt) passed 292 calls.

## Prior work and remaining question

Reduction, interpolation and variance correction are well established in [ImageJ's implementation](https://imagej.net/ij/developer/source/ij/plugin/filter/GaussianBlur.java.html). The [libass cascade](https://github.com/libass/libass/blob/0.17.4/libass/ass_blur.c) already combines smooth reduction and expansion with short filters. [Finding Fast Filters](https://arxiv.org/html/2607.20634v1) searches compositions of multirate filters. These measurements do not establish leadership over the fastest published implementations. The defensible engineering result is the measured CPU tradeoff from separating fine input coverage, sparse Gaussian evaluation and row reconstruction, plus the motion control experiment.

The next decisive challenge is a tuned independent multirate baseline with the same input coverage, boundary convention, vectorized output and task budget. Evaluate physically matched native-scale motion, difficult textures, other chips and more observers. Include Default in the same 4K blind trial. There is no decision yet on the smallest acceptable differences.

## Run locally

From this directory on Apple Silicon with Xcode, Python 3.14, NumPy and Pillow, use a new scratch directory. The standalone version uses native source files from this checkout and needs no photos or benchmark dependencies beyond the input image.

```bash
work=$(mktemp -d)
bash prototype.sh "$work"
python3 render.py "$work" photo.jpg "$work/fast.png" --sigma 64 --tasks 4
python3 render.py "$work" photo.jpg "$work/smooth.png" --sigma 64 --tasks 4 --smooth
python3 record.py | diff - results/record.txt
shasum -a 256 -c manifest.sha256
```

The renderer supports opaque images, σ24–96, replicates the last column if width needs padding and writes a new file. It is opt-in and separate from production. For the full experiment use the [existing preparation](../shared_pass/PROTOCOL.md) including both gallery batches, libass 0.17.4, SciPy and the parent scratch trees. Run `bash replay.sh AUTHORS PUBLISHED SHARED NEW` with absolute paths. Open NEW/player/index.html. Archived human decisions and exploratory timings are retained separately. Replay reproduces the final comparisons with the consolidated source. The measurements were collected in stages.

CSV method keys use c for the staged cascade, t for triangular weighting, q/v for streamed rows and r/s for the circular-buffer versions. Numerals give input cell, reduced spacing and output spacing. A negative final spacing means that coarse knots are subdivided. The p prefix indicates the task budget. Pilot start/refine/stripe/tent and pan/shifts files are exploratory. The claims here use the later final, workers, last and one series.
