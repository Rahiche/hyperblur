# Removing Weave’s last full-screen draw

The [previous on-chip version](IMPELLER.md) finished just behind Flutter’s direct paint on the matched 4K city comparison. The new version keeps the same animated Flutter scene, covers every pixel and hands a packed grid to the window layer. The app never writes out a separate full-resolution blurred image during live rendering. Core Animation still has to magnify the grid during composition.

## Flutter profile results

One Apple M3, macOS 26.3, Flutter 3.47.5, Impeller Metal, σ64, opaque full-screen scene. The comparison uses `Paint.imageFilter` on the same scene shader. Both paths avoid a Flutter source snapshot. Each row is its own paired comparison of the 255-interval version (`tent8`) and Flutter (`enginePaint`).

| Timing boundary and scene | Weave, ms | Flutter, ms | Matched saving, ms | Blocks won | p95, Weave / Flutter, ms |
|---|---:|---:|---:|---:|---:|
| 4K city through app handoff | 14.972 | 15.882 | 0.628 | 158/180 | 15.885 / 16.551 |
| 4K city including a second full-size composition | 14.244 | 15.493 | 1.337 | 169/180 | 15.601 / 16.391 |
| 4K tide through app handoff | 15.497 | 15.787 | 0.378 | 48/60 | 16.083 / 16.343 |
| 4K drift through app handoff | 15.361 | 15.932 | 0.613 | 56/60 | 16.108 / 16.661 |
| 1080p city through app handoff | 9.443 | 9.447 | 0.015 | 34/60 | 9.577 / 9.575 |

At 1080p the two methods effectively tied. The 4K city GPU spans were 13.575 and 14.707 ms in the ordinary run. Eight of 720 Weave frames and 23 of 720 Flutter frames exceeded 16.67 ms. With Metal timing and the extra composition disabled both methods delivered 60.0 app frames/s in a separate run. There was no measured frame-rate increase on this display.

In one additional 4K city launch with all five paths interleaved, the rounded grid took 13.239 ms, Weave Live 14.434, Minimax 15.121, Flutter blur on an image 15.380 and Flutter direct paint 14.761. The rounded grid won 48, 55, 55 and 51 of 60 matched blocks respectively. The three image-based controls include a new full-size snapshot.

The two city rows each use three launches, seeds 812, 204 and 548. Tide, drift and 1080p each use one launch. The [scheduler](paired.dart) randomizes method order, draws the same poses and omits the first frame of each five-frame block. A launch contains three rounds of 80 recorded frames per method. A win is a lower median for the same four poses. The matched saving is the median of the differences within blocks. Time and p95 columns aggregate round statistics by median within a launch and then by median across launches. Compare within rows because clocks and background load vary between runs.

**Timing boundary.** The ordinary run starts at Flutter vsync and ends at the latest of raster finish, GPU completion and assignment of the corresponding IOSurface to the Flutter layer. The [report](pass_report.py) validates the route marker, surface identity, crop flag and submission counts, dropping the entire matched block on ambiguity. All 180 blocks survived in each of the two city rows.

**Charging for scaling.** In `--mirror` the [runner](impeller/CheckLayer.swift) also sends every live surface through CARenderer into a full-size BGRA8 target using the same crop and producer queue. The timer extends through completion of this GPU work. Match the extra submission to the layer assignment and take the latest completion since spans can overlap. This duplicates composition inside the app for both methods. The window server’s own rendering, physical scanout and input latency remain unmeasured. An early mirror rendered the previous pose during Flutter’s open transaction. We discarded its timings, deferred the mirror until the transaction closed and verified the current pose with `--capture`.

## What changed

* **Fused compute** (`write`) filters four grid points in a threadgroup, then interpolates and writes a 32×32 block. This removed a separate draw but retained all 8.3 million output writes. In the pilot it took 15.622 ms against 15.632 ms for the previous Metal draw and 15.347 ms for Flutter paint.
* **Layer scaling** (`layer`) writes only a padded 128×72 rectangle in Flutter’s existing 3840×2160 surface. The active 121×69 grid begins at the top left. A [layer crop](https://developer.apple.com/documentation/quartzcore/calayer/contentsrect) starts at half a texel and covers 1/32 of the width and height. [Linear magnification](https://developer.apple.com/documentation/quartzcore/calayer/magnificationfilter) interpolates the result. The runner resets the crop on ordinary frames. It still allocates a full-size surface. This first version won 14 of 20 pilot blocks against Flutter but retained the old one-code step on the 31-pixel comb.
* **Weighted grid** (`tent`) uses [Metal tile memory](impeller/pass.metal) to distribute every column between adjacent nodes in proportion to its position. The next kernel applies the vertical weights at four-pixel stripe centers. Guard values replicate viewport edges. Both this weighting and linear reconstruction have an ideal tent variance of 1/6 cell² per axis. The residual Gaussian variance is 4 − 1/3 cell². The shader groups adjacent weights into 7×7 bilinear reads per node. This variant won 146/179 ordinary city blocks against Flutter, with a 0.733 ms paired saving, and 159/180 mirror blocks with a 1.207 ms saving. The simpler layer variant was 0.147 ms faster on the median paired block.
* **Rounded grid** (`tent8`) rounds only the filtered coefficients before the layer magnifies them. This avoids tiny changes in the wider live surface causing whole-code transitions when converted to 8-bit RGB. The default uses 255 equal intervals from zero to one.

## Image and motion checks

The Gaussian comparison uses the same clamped σ64 reference in encoded RGB as [the earlier study](IMPELLER.md). The measured 10–90% widths were 166 pixels for both weighted versions and 162 for Flutter paint and the old grid. The target is about 164 pixels. The calibrated Flutter filter setting was 110.855.

| Path | Minimum PSNR across six pictures | Peak error /255 | Minimum PSNR across four live 4K scenes | Peak error /255 |
|---|---:|---:|---:|---:|
| Original layer grid | 52.05 dB | 3.73 | — | — |
| Weighted grid | 55.99 dB | 2.43 | 53.58 dB | 3.23 |
| Rounded grid, 255 intervals | 55.99 dB | 2.43 | 53.17 dB | 2.96 |
| Flutter direct paint | 41.69 dB | 9.51 | 46.52 dB | 8.61 |

The picture tests include four Flutter scenes and two smaller photographs. For the layer variants, CARenderer expands the actual computed coefficients. In the separate window check, the runner draws the four generated scenes directly into the BGRA10_XR window surface and reads the BGRA8 mirror after completion. The reference input for each live scene is its matching sharp window render. The two photos remain offscreen. Readbacks and waits are confined to verification.

**Flicker checks.** The [motion test](fine.dart) follows the translated content and, separately, checks the same physical pixels from frame to frame. This distinction matters for a layer conversion that adds spatial variation even to flat fields. A tracked point can travel between two slightly different output codes in an otherwise stationary image.

| Rounded grid, 255 intervals | Maximum change at fixed pixels /255 | Maximum change following the pattern /255 |
|---|---:|---:|
| 4K picture, integer steps | 0 | 0 |
| 4K window mirror, integer steps | 0 | 2 |
| 1080p picture, quarter steps | 1 | 1 |
| 1080p window mirror, quarter steps | 1 | 3 |

At 4K we sampled 90,736 interior locations per frame for each of four pattern sets over 32 shifts. The unrounded weighted grid still changed by one code at fixed pixels on the fourth set in the window. Rounding eliminated that change. For quarter steps we interpolated between adjacent input masks, added the transposed 31-pixel comb set and tested 128 shifts per set at 14,536 points. Tracking used the nearest pixel. The rounded version changed at fixed locations on the first set’s diagonal at half-pixel phases. The other four sets had no fixed-pixel changes. Flutter paint also reached one code at fixed positions on the quarter-step test and two codes when tracked in the window. Neither 254 nor 256 intervals removed the residual. These results do not guarantee flicker-free output on arbitrary content.

## Scope and reproduction

This is a local full-screen experiment in the generated macOS profile runner. It intercepts Metal encoding in its own process, uses a marker underneath opaque content and assumes the measured Impeller tile layout and sample coverage. It requires a writable window surface. It has no production integration for arbitrary Flutter widgets, transparency, clipped panels or sharp overlays. No public HyperBlur API or Flutter installation changed.

Verify the [saved measurements](../results/weave/reconstruction) with Python 3.10+ and the standard library. Run the lab on a compatible Apple silicon Mac with Flutter and Xcode. For new image scores use a Python environment with NumPy, SciPy and Pillow. Keep the window visible and run a single lab at a time during capture.

```sh
python3 -B benchmarks/weave/verify_reconstruction.py
lab=benchmarks/weave/run.py
python3 "$lab" build
python3 "$lab" live --direct --methods tent8 --width 1920 --samples 600 --repeat 1
```

The following runs use the default four SIMD groups and three rounds. Omit `--mirror` to measure the ordinary app handoff. Use `--scene 1` for tide and `--scene 2` for drift.

```sh
for seed in 812 204 548
do
  python3 "$lab" live --direct --methods tent8,enginePaint --paired --metal \
    --width 3840 --samples 80 --seed "$seed" --name "normal-$seed"
  python3 "$lab" live --direct --methods tent8,enginePaint --paired --metal --mirror \
    --width 3840 --samples 80 --seed "$seed" --name "extra-$seed"
done
python3 -B benchmarks/weave/pass_report.py build/weave/normal-{812,204,548}
python3 -B benchmarks/weave/pass_report.py build/weave/extra-{812,204,548}
python3 "$lab" live --direct --methods tent8,stable,minimax,engine,enginePaint \
  --paired --metal --width 3840 --samples 80 --seed 812 --name controls
python3 -B benchmarks/weave/pass_report.py build/weave/controls
```

Run the image and motion checks with `--capture` for the live layer or omit it for pictures. Set `--intervals 254` or `--intervals 256` to test the alternate spacing.

```sh
python3 "$lab" quality --width 3840 --methods tent8,enginePaint --direct --capture --name window-q
python3 -B benchmarks/weave/report.py build/weave/window-q
python3 "$lab" fine --width 3840 --methods tent8,tent,enginePaint --direct --capture --name window-f
python3 "$lab" fine --width 1920 --methods tent8,tent,enginePaint --direct --capture --quarters --name quarters
python3 -B benchmarks/weave/live_report.py build/weave/window-f build/weave/quarters
```
