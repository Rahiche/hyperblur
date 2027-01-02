# HyperBlur Metal Lab

A real-time, full-frame blur for Apple GPUs. The [Swift encoder](Core/HyperBlur.swift) and [Metal kernels](Core/HyperBlur.metal) take an ordinary BGRA8 texture and write a second texture at its original resolution. The [Mac app](UI) lets you move the image, compare filters and run the tests locally. This is independent of the Flutter package.

**On one 10-core Apple M3, HyperBlur used 19.8–28.2% less median GPU time than MPS Gaussian, the faster Apple filter in every main test.** At 4K with a measured 82 px edge transition, HyperBlur took 0.886 ms, MPS 1.123 ms and Metal-backed Core Image 2.834 ms. Including a fresh GPU pan and full-size wipe reduced the advantage over MPS to 9.2% in that case.

[Open the comparison](results/Comparison.png) · [Timings, p95 and all launches](results/Measurements.md) · [Image checks](results/quality.json) · [Raw recordings](results) · [Hardware and compiler](results/machine.txt)

![Tokyo, Alpine, isolated lights and fine patterns with the three filters](results/Comparison.png)

## Try it

Open **HyperBlur Metal Lab.app** on an Apple silicon Mac with macOS 14 or later. The bundle contains its compiled shaders and both photos. To build locally, use Xcode with its Metal tools and run these commands from this directory.

```sh
./build.sh
open "build/HyperBlur Metal Lab.app"
```

* Drag anywhere across **Wipe**. Choose **MPS** or **Core Image** to compare against the Apple filters. **Pair** places the same center crop on each side. **Full** shows the complete HyperBlur image.
* Select a photo, **Lights** or **Patterns**. Press Space for a moving source. The preview pans the sharp texture on the GPU and re-filters every frame. When the view is still, moving the divider only redraws the comparison.
* **Open image** (⌘O) reads a local image and fills the 16:9 frame, cropping as needed. Import uses Image I/O orientation, an opaque dark matte and a little horizontal overscan for moving tests. **Export PNG** (⌘S) saves the full, stationary HyperBlur result at the selected size.
* The first preview runs a short benchmark. After changing the scene, size or strength, press **Run benchmark** (⌘R). It pauses motion, calibrates the blur and times 90 frames per method after 12 warmups, rotating four offsets of that scene. **CSV** saves all samples. The test includes the full output write. Presentation and PNG encoding are outside the timer.
* Strength is in source pixels. A value of 32 aims for an 82 px transition. A 4K result shown in the same window looks less blurred than 1080p at the same setting. Double the strength to keep similar coverage.

## M3 measurements

macOS 26.3 (25D5087f), 8 GB unified memory, AC power. Values are pooled median GPU milliseconds, lower is better. Each row covers 720 paired frames per method. Edge widths are measured averages rounded to one decimal. The last column compares the complete moving-scene GPU workload with the faster Apple option.

| Output | Strength | Edge widths, HB / MPS / CI | HyperBlur | MPS Gaussian | Core Image | Blur time saved | Pan + blur + wipe time saved |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1920×1080 | 16 | 41.0 / 41.1 / 41.1 | 0.274 | 0.360 | 0.807 | 23.8% | 15.4% |
| 1920×1080 | 32 | 82.0 / 82.0 / 82.0 | 0.246 | 0.341 | 0.825 | 27.9% | 20.7% |
| 1920×1080 | 64 | 164 / 164 / 164 | 0.277 | 0.385 | 1.049 | 28.2% | 14.5% |
| 3840×2160 | 16 | 41.0 / 41.1 / 41.1 | 0.983 | 1.225 | 2.811 | 19.8% | 8.6% |
| 3840×2160 | 32 | 82.0 / 82.0 / 82.0 | 0.886 | 1.123 | 2.834 | 21.1% | 9.2% |
| 3840×2160 | 64 | 164 / 164 / 164 | 0.845 | 1.056 | 2.902 | 20.0% | 8.0% |

HyperBlur won all six launch medians in each row in both workloads. At 4K / 32, the blur p95 was 1.388 ms versus 1.833 ms for MPS and 5.298 ms for CI. The moving workload took 2.316 / 2.551 / 4.228 ms at the median and 4.243 / 4.463 / 6.357 ms at p95. There were individual losses. CPU waits and tail latencies varied with load, including a higher synchronous p95 for HyperBlur than MPS at 4K / 16. At 1080p the median benefit narrows in the separate six-way controls, to about 8–14%. Use the [launch tables and controls](results/Measurements.md) to judge sensitivity to scheduling.

The results cover these public APIs on this Mac. They do not establish a speedup on other chips, a higher display frame rate, an energy saving or superiority to all possible custom Apple pipelines. The iOS core passed an arm64 iOS 16 cross-compile. No phone measurements were taken.

## What changed during development

1. **Cover every pixel.** A cheap 8×8 box average followed by coarse filtering looked plausible on a still photograph. At strength 16 it produced a 13-level brightness range on moving fine gratings and a worst tracked jump of five levels. The new first pass evaluates a separable, overlapping 8-tap tent with weights [1,3,5,7,7,5,3,1]/32 every four pixels. Hardware bilinear sampling combines adjacent weights. The first intermediate is RGBA8. A second pass uses [1,3,3,1]/8 to move onto an 8-pixel lattice. Two guard cells on each side preserve the clamped source border even for partial cells.
2. **Do wide filtering on the small image.** Two separable kernels smooth and decimate together. Adjacent positive weights share a linear fetch. The plan precomputes tap offsets and weights once per strength. The filter uses a finite Gaussian-like envelope on this lattice, with variance reduced for the two initial filters and reconstruction. Grid spacing is 8 times the nearest positive integer to strength/16. Later intermediates are RGBA16Float. The nonnegative kernels avoid sharpening lobes.
3. **Smooth the coarse grid.** The initial linear reconstruction left more visible directional variation on small highlights. A subdivision pass averages adjacent knots at odd locations and uses [1,6,1]/8 at even ones. One bilinear read per final output pixel then expands the refined grid. At strength 16, the half-height radius range of a disc dropped from 2.0% to 0.8% and the peak tracked lights change fell from two levels to one. In the 4K variants run this cost 0.996 ms versus 0.889 ms for the simpler linear path. MPS took 1.233 ms in the same run.

The [variant timings](results/variants.csv) keep the alternatives runnable. **Area** uses disjoint 8×8 means, **Short** uses a shorter first tent, **Direct** samples a wide tent in one pass, **Linear** uses the two-stage filter with direct interpolation, and **Precise** uses the Linear design with a half-float first intermediate. At 4K / 32, Direct took 0.952 ms and Precise 0.936 ms versus 0.862 ms for the selected implementation. These are complete configurations, with different grid spacings. There is no claim that each timing difference isolates one instruction.

## Visual checks

[Quality.swift](Lab/Quality.swift) scores measured behavior without a reference-image error target. Tests use strengths 16, 32 and 64. The 1281×769 geometry deliberately misses tile boundaries.

* **Aliasing and flicker.** Nine signals include sinusoidal periods around 2, 4, 8 and 16 pixels, a seven-pixel square pattern, isolated lines and alternating pixels. Compare fixed and tracked interior points over 32 one-pixel shifts. Also test 32 quarter-pixel shifts using interpolated source rows. The largest measured jump and total spatial/phase range were each one level out of 255 with HyperBlur. MPS was steadier on some patterns.
* **Natural detail and highlights.** Track interior RGB samples on every third pixel as Tokyo and the colored lights move one pixel for 32 steps. The peak was one level on both scenes. Tokyo RMS was 0.168–0.217 levels versus 0.138–0.151 for MPS. This is a small but measurable stability tradeoff.
* **Shape and softness.** Check monotonicity, edge centering, horizontal, vertical and diagonal 10–90% widths, and the half-height radius in 72 directions around an off-grid disc. The HyperBlur radius range divided by its minimum was 0.8–1.2%. There were no backwards steps on the three profiles.
* **Gradients, alpha and edges.** The ramp retained every level between the output endpoints with at most a one-level step. Constant channels were unchanged. A premultiplied colored disc preserved the alpha relationship. A one-pixel white rim on black read 131, 129 and 128 respectively at the midpoint of each side, with a black center. [Metal validation](results/tests.txt) also covered 128 constant textures, including 1×1 and odd sizes, and invalid inputs.
* **Inspection.** The rendered comparisons retain soft, rounded lights, smooth mountain silhouettes and a uniform fine checker region. The larger checker pattern remains visible at strength 16 in all three outputs. The preview sheet is downscaled. Use **Export PNG** for native pixels. An 8-bit ramp can still show bands, and content outside these tests can expose other artifacts.

## How to reproduce

From this directory, use Python 3 with the standard library, Xcode and an Apple silicon Mac. The app build uses only system frameworks and the two existing JPEGs under the repository's `docs/assets`. Rebuilding writes to the local `build` directory. Close animated previews and avoid other GPU work during timing.

```sh
python3 report.py results  # Validate and regenerate the saved tables
./run.sh                  # Rebuild, run three launches per main workload, controls and image tests
./check-ios.sh            # Compile the two Core files with the iPhoneOS SDK
```

To repeat the full six-launch protocol, use a fresh directory for each batch. The reporter recognizes a second set of timings inside `first/`.

```sh
./run.sh build/repeat
./run.sh build/repeat/first
python3 report.py build/repeat
```

The saved files combine two runs of the same primary algorithms. Between them the harness added the API smoke tests, a device check, a check for changes specifically in the blurred region and a variance correction to the experimental Short alternative. The secondary controls and image results use the final build. The command-line executable also accepts individual jobs.

```sh
bin="build/HyperBlur Metal Lab.app/Contents/MacOS/HyperBlur"
MTL_DEBUG_LAYER=1 "$bin" --test
"$bin" --bench build/blur.csv 731
"$bin" --stream build/stream.csv 731
"$bin" --quality build/quality.json
"$bin" --preview build/comparison.png
```

### Timing protocol

* [Calibrate](Lab/Check.swift) with four step positions, interpolating 10% and 90% crossings. Target width is 2.563103 times the requested pixel strength. Keep the closest measured setting over up to four trials. The main three filters needed no adjustment at 16, 32 or 64. The reporter checks strength match, complete paired samples, positive timestamps, changing frames and balanced positions.
* [Encode](Lab/GPU.swift) with one Metal device and queue, identical private 2D BGRA8Unorm inputs and destinations, premultiplied encoded SDR values, clamp-to-edge boundaries and full output at the source size. MPS has explicit clamp mode. Core Image uses a reused Metal queue context, software rendering and intermediate caching disabled, a new image graph per frame, clamped extent and an exact crop. Color management is disabled in the working space. CI's RGBA8 setting beat its half-float working format. The six-way controls also tested MPS box and tent kernels with measured odd widths.
* [Schedule](Lab/Bench.swift) one complete method per command buffer. After warmup, shuffle method order and rotate positions so every method occupies each slot equally. Reuse allocations and filter plans. The normal workload cycles four private textures with different contents, including two Tokyo crops, Alpine and generated lights. The photos are 1376×768 assets scaled during setup. The filters operate on the full 1080p and 4K textures. The moving test regenerates a different pose on the GPU every round and repeats it for each method.
* Measure completed GPU end minus start, including dispatches, scratch work and final output. The [moving workload](Lab/Stream.swift) additionally includes source motion and another full-resolution render of the 42% wipe. It ends before the window system. Setup, input upload, readback, display synchronization and encoding to disk are excluded. There are 12 warmups then 120 measured frames per primary method per launch. No samples are trimmed. The CSV's host_ms field measures CPU submission except in **serial**, where it covers creation through a blocking wait for completion. Only the latter is used for synchronous latency.
* **Scope.** This path targets broad softening at 12–80 pixels, with measured wins at 16, 32 and 64. It assumes a fresh full image, ordinary SDR textures and Apple GPU family 4 or later. Extremely small blur radii, HDR, separate alpha workflows, animated changes across grid-spacing thresholds and regional effects would need separate tuning.

## Use the encoder in a Metal app

Add [both Core files](Core) to your app target. Compile the shader into its Metal library. Allocate two distinct, equally sized `.bgra8Unorm` textures, one shader-readable and the other shader-writable. Use premultiplied channels. The caller owns submission and synchronization.

```swift
let blur = try HyperBlur(device: device, library: device.makeDefaultLibrary()!)
let plan = try blur.plan(width: input.width, height: input.height, strength: 32)

// Reuse the plan on one serial queue for changing inputs of the same size.
let command = queue.makeCommandBuffer()!
try plan.encode(command, from: input, to: output)
// Encode consumers of output on the same command buffer here.
command.commit()
```

Create a new plan on a size or strength change and separate plans for concurrent queues. The encoder never reads pixels back to the CPU. The macOS UI and benchmark dependencies stay outside the core.

## Research behind the choices

Apple describes MPS Gaussian as a fast approximation and specifically discusses box and tent performance, which motivated testing those filters as controls. [MPSImageGaussianBlur](https://developer.apple.com/documentation/metalperformanceshaders/mpsimagegaussianblur) · [MPSImageTent](https://developer.apple.com/documentation/metalperformanceshaders/mpsimagetent)

Core Image exposes its radius in pixels. The test measures the visible result, extends the input at the edges and renders into the same command stream. [CIGaussianBlur](https://developer.apple.com/documentation/coreimage/cigaussianblur) · [Clamping](https://developer.apple.com/documentation/coreimage/ciimage/clampedtoextent%28%29) · [Metal rendering](https://developer.apple.com/documentation/coreimage/cicontext/render%28_%3Ato%3Acommandbuffer%3Abounds%3Acolorspace%3A%29) · [Apple's video pipeline guidance](https://developer.apple.com/videos/play/wwdc2020/10008/)

The multiscale design draws on Bjørge's asymmetric reduction and reconstruction in Dual Filtering and on the repository's earlier work with coarse grids. The actual coefficients, paired separable kernel and subdivision here differ from a stock Dual Kawase chain. [Arm SIGGRAPH 2015, slides 20–25](https://developer.arm.com/cfs-file/__key/communityserver-blogs-components-weblogfiles/00-00-00-20-66/siggraph2015_2D00_mmg_2D00_marius_2D00_notes.pdf#page=21) · [Sigg and Hadwiger on hardware interpolation](https://developer.nvidia.com/gpugems/gpugems2/part-iii-high-quality-rendering/chapter-20-fast-third-order-texture-filtering)

The timing and device checks follow Apple's descriptions of command-buffer timestamps and nonuniform dispatch. [GPU timestamps](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpustarttime) · [Metal feature tables](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf)
