## Unreleased

* Added optional one-frame preparation on Android and iOS, decoder read-ahead on Android, and short-clip seeking for hardware video. Existing playback stays on demand. Fixed Android surface cleanup and rewind with a queued frame.
* Added the separate [video_player backend](https://github.com/Rahiche/hyperblur/tree/main/packages/hyperblur_video_player) for selected silent files. Published mobile timing breakdowns with raw samples, motion controls and paused-scene checks.

* Added experimental `HyperBlurVideo` and `HyperBlurVideoController` for silent local AVC backgrounds. Android 10+ and iOS 17+ can filter hardware-decoded frames directly into Flutter textures without an intermediate full-size RGB image.
* Added a runnable video example and physical phone measurements for full-size blur, a rounded panel and compact output. The measurements separate native rendering, video updates and Flutter frame spans.

* Added opt-in `HyperBlurStream` for cached horizontal profiles, direct reduction of changing card stacks and symmetric sampling of individual frames. Existing rendering defaults remain unchanged.
* Added physical Android feed and hardware-decoder studies, raw timings, quality checks and three new 1080p and 4K recording pairs.

* Added experimental `HyperBlurBlend` for animated reveals between two fixed full-size layers, and `filterReduced` for caller-owned guarded grids. Existing defaults remain unchanged.
* Published four physical Android comparisons, synchronized native draws on three phones, a continuous-summary lower bound and three new macOS demo pairs.

* Added opt-in `HyperBlurPanCache` for known integer translation. Interpolate a retained first pass using conditional partial sums, hardware filtering or nearest alignment. The default tolerance is zero.
* Added native Metal kernels for multi-axis transport with declared damage, single-axis strip estimation and an exact line-history control. Added motion probes, two-resolution pan recordings and device results.

* Added opt-in `HyperBlurAtlasCache` with physical damage rectangles, a local area budget for scattered edits, refresh diagnostics and experimental grid patching. Existing blur defaults are unchanged.
* Added independent Metal and CPU scrolling experiments, live Flutter comparisons and two pairs of full-resolution city recordings.

* Added `HyperBlurAtlasPipeline.processRegion` and `HyperBlurAtlas.coverage` for preparing and drawing a local atlas from a full-size source.
* Added four opt-in bilinear sparse patterns, including a minimax permutation for smooth inputs. Dense fallback is automatic on older runtimes. Matching textures can cause severe flicker. Existing defaults are unchanged.

* Added optional triangular and fitted overlap for moving detail, a tracked translation test and live comparisons with matching filter counts.

* Added a second continuous target with `truncatedGaussian: true`. Verified the minimum level counts for both target families under adjacent variance interpolation.
* Added opt-in bilinear dense reduction, `reduceImage` and `HyperBlurAtlas.fromGuardedImage`. The new reduction falls back to explicit texture reads on older Flutter runtimes.

* Added HyperBlurAtlasPipeline.continuous for fitted 4, 5 or 7 level banks on opaque scenes, plus independently executable interpolation bounds and 4K Metal and CUDA tests.
* Added HyperBlurAtlasPipeline for up to eight wide blur strengths of one full-size image. Draw separate levels, batch disjoint patches, or interpolate between levels on opaque images. Existing rendering defaults are unchanged.
* Added live Android and macOS measurements, texture probes and the Depth in motion demo.

## 0.4.0

* Added optional `HyperBlurSampling.spectral` for balanced and temporal full images at stride 32. The new layout retains the row, column and cubic guarantees.
* Added `HyperBlurReconstruction.fitted` and `.cached` at stride 32, with corrected texture coordinates in scopes and `HyperBlurImage.fromField`. Both use an extra pass. Existing defaults remain unchanged.
* Added a CPU prototype, motion sweeps, numerical checks and native macOS particle comparisons.

## 0.3.0

* Added `HyperBlurPanelGroup` to draw a union of rounded regions from one shared field.
* Added `HyperBlurScope.sampleFullImage`, `HyperBlurPipeline.processImage(preserveEdges: true)`, and `HyperBlurImage.fromField`. Balanced and temporal full images at stride 32 use complementary 2×2 footprints and phase-balanced residual weights over the supported range.
* Changed capture costs. Fast renders directly to the grid. Balanced and temporal oversample it. The legacy `exact` tier now uses full-resolution input and dense reduction in a scope or image pipeline. Expect changes in appearance and memory usage.
* Fixed static background replacement, idle controller refresh, live ticker toggling, device pixel ratio changes, affine coordinate mapping, edge registration and history reset. Updated sRGB handling, alpha clamping and fractional scroll sampling.
* Made stochastic wide-radius standalone filtering opt-in. Added strict shader warm-up for diagnostics.
* Added pixel tests, reproducible frame traces and native benchmark protocols. Corrected older speed, memory, precision and display-rate claims.

## 0.2.0

* Introduced shared background capture, card widgets, an explicit image pipeline, optional temporal smoothing and dithering. The original sampled image tiers had incomplete pixel coverage.

## 0.1.0

* Initial widgets, coarse image viewer, blur scale helpers and experimental shaders.
