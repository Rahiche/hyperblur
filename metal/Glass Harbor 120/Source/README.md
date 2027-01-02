> This local 120 fps test build starts with [Light Run](Examples/Glass/README.md). The original film recordings and library benchmarks below are from the published example.

# HyperBlurMetal

A wide, approximate blur for existing Metal pipelines on iOS and macOS. Encode a blur between a video or game texture and your next render pass, keeping both textures on the GPU. The package includes its Metal shaders and has no external dependencies.

[![Frosted glass bubbles over a Blender open movie, with live GPU measurements on an iPhone 16 Pro](Examples/Glass/Preview/GlassHarbor.jpg)](https://cdn.jsdelivr.net/gh/Rahiche/HyperBlurMetal@e48c8b7/Examples/Glass/Preview/GlassHarbor-iPhone.mp4)

**[▶ Watch on iPhone 16 Pro](https://cdn.jsdelivr.net/gh/Rahiche/HyperBlurMetal@e48c8b7/Examples/Glass/Preview/GlassHarbor-iPhone.mp4) · [▶ Watch on Mac M3](https://cdn.jsdelivr.net/gh/Rahiche/HyperBlurMetal@e48c8b7/Examples/Glass/Preview/GlassHarbor-Mac.mp4) · [Run Glass Harbor in Xcode](Examples/Glass)**

Switch between Apple MPS and HyperBlur while *Sintel* or *Cosmos Laundromat* plays. Tap the title to change films, load a local video or drag up to 100 bubbles. They all sample one blurred texture.

On the recorded iPhone 16 Pro, the 4096×1744 *Sintel* blur at strength 32 took **2.15 ms** with HyperBlur and **3.29 ms** with MPS (median of 60 matched frames). [Both films, raw data and timing method](Examples/Glass#recorded-runs)

Film excerpts and previews feature [*Sintel*](https://durian.blender.org/sharing/) and [*Cosmos Laundromat*](https://gooseberry.blender.org/license/) by Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). [Credits and edits](Examples/Glass/Media/FilmCredits.md)

**When is it worth trying?** If you already have a full-size BGRA8 texture and a wide blur takes a measurable share of your frame budget, test this filter against MPS. In one Apple M3 study, a 4K blur at strength 32 took **0.886 ms vs 1.123 ms** for MPSImageGaussianBlur, saving **0.237 ms** of median GPU time. The two filters had the same measured 82-pixel edge transition.

**When to stay with Apple.** Prefer SwiftUI materials or UIVisualEffectView for a system backdrop. HyperBlurMetal has no view capture, vibrancy or accessibility behavior. Prefer MPS or Core Image for small radii, other formats, existing filter graphs or when matching their specific blur appearance matters. Converting, uploading or reading back a frame just to call this library can cost more than the blur saves.

## Installation

In Xcode, choose **File → Add Package Dependencies**, enter [https://github.com/Rahiche/HyperBlurMetal](https://github.com/Rahiche/HyperBlurMetal), select **Exact Version** `0.1.0` and add the **HyperBlurMetal** product to your target.

For a Swift package, add this entry to `dependencies`.

```swift
.package(url: "https://github.com/Rahiche/HyperBlurMetal.git", exact: "0.1.0")
```

Add this product to your target's dependencies.

```swift
.product(name: "HyperBlurMetal", package: "HyperBlurMetal")
```

## Use in an iOS renderer

This example takes two textures from the renderer. Create the filter and plan during setup. Encode once per frame after ending any previous encoder on the command buffer.

```swift
import HyperBlurMetal
import Metal

final class FrameBlur {
    private let plan: HyperBlur.Plan

    init(device: MTLDevice, width: Int, height: Int) throws {
        let filter = try HyperBlur(device: device)
        plan = try filter.plan(width: width, height: height, strength: 32)
    }

    func encode(into command: MTLCommandBuffer,
                source: MTLTexture, destination: MTLTexture) throws {
        try plan.encode(command, from: source, to: destination)
    }
}
```

The caller can sample `destination` in the next pass, then commit and present as usual. The plan owns its scratch textures and retains the filter. For multiple sizes or strengths, keep a single `HyperBlur` per device and build the plans you need. Reuse a plan on a serial command queue. Use separate plans for work that can overlap across queues.

Xcode compiles the shader into the package resource bundle. Command-line SwiftPM can instead copy the source into that bundle, in which case the library compiles it at initialization. No application shader files or build scripts are required.

### Requirements

- Swift tools 5.9 or later, iOS 15+ or macOS 12+, Metal GPU supporting `.apple4` or newer. The simulator has a separate dispatch path for correctness tests.
- Source and destination must be distinct, non-overlapping, single-sample 2D `.bgra8Unorm` textures of the plan's dimensions, on the same device as the command buffer. Dimensions are 1–16,384 pixels per axis, subject to device limits and allocation capacity. Use base mip level zero.
- Set `.shaderRead` on the input and `.shaderWrite` on the output. Add `.shaderRead` to the output if sampling it later. Use ordinary GPU-backed textures with framebuffer-only mode disabled. For a framebuffer-only drawable, render the blurred texture into the drawable in a subsequent pass.
- Use opaque or premultiplied SDR color. The filter processes stored channel values and clamps to the original border. It performs no color conversion. Convert YUV camera surfaces to BGRA before encoding.
- Strength is a finite value from **12 through 80 in source pixels**. It approximates sigma. A 10–90% step transition is about 2.56 times the strength. Output can differ from a Gaussian in highlight shape, fine moving detail and gradients. Check your content, particularly when animating strength.

## Performance scope

The table shows median **GPU milliseconds** for the production filter in the original lab on one 10-core Apple M3 with 8 GB of memory running macOS 26.3. A separate comparison checked the Swift package against the original implementation on the same Mac. All 28 tested outputs were byte-identical.

| Output | Strength | HyperBlur | MPS Gaussian | GPU Core Image Gaussian |
|---|---:|---:|---:|---:|
| 1920×1080 | 16 | 0.274 | 0.360 | 0.807 |
| 1920×1080 | 32 | 0.246 | 0.341 | 0.825 |
| 1920×1080 | 64 | 0.277 | 0.385 | 1.049 |
| 3840×2160 | 16 | 0.983 | 1.225 | 2.811 |
| 3840×2160 | 32 | 0.886 | 1.123 | 2.834 |
| 3840×2160 | 64 | 0.845 | 1.056 | 2.902 |

Each case pooled 720 warmed, interleaved samples per method across six launches. The lab matched 10–90% edge widths, used full-size private BGRA8 textures with clamped borders, varied source content and disabled Core Image intermediate caching. The timer covered GPU work through the output write. Setup, upload, CPU time, display and readback were excluded.

Blur alone used 19.8–28.2% less median GPU time than MPS and 65.0–73.6% less than Core Image. Adding a GPU pan and a full-resolution wipe narrowed the MPS savings to 8.0–20.7%. At 4K and strength 32, that combined workload took 2.316 ms vs 2.551 ms. App frame rate also depends on other GPU and CPU work. Performance varies with device, load and scheduling.

## Check your device

Open `Package.swift` in Xcode. The correctness suite checks moving edges, bright borders, odd sizes, premultiplied alpha, moving high-frequency stripes and invalid inputs. The optional timing test runs on hardware only.

1. Select the HyperBlurMetal scheme and a connected physical iPhone or iPad as the run destination. Configure local test signing if requested.
2. Under **Edit Scheme → Test**, choose **Release**. Set the enabled environment variable `HYPERBLUR_BENCHMARK` to `1` for Test, using the test plan's configuration if the scheme uses a test plan. Disable GPU capture and Metal API validation for timing.
3. Run **Product → Test**. In the test log, find `DeviceComparisonTests.testMPSComparison`. Record the device and OS, repeat on a cool device and compare both median and p95. There is no speed threshold.
4. Profile your own source format and presentation pipeline before adopting the filter. The included comparison uses two synthetic BGRA8 inputs at 1080p and 4K, strength 32 and clamped edges. It rotates the order of HyperBlur and MPS, discards 12 warmups and records 120 command buffers per method per size. It uses the same nominal strength for both. Check effective edge width on your device if visual differences matter.

On an Apple silicon Mac, the equivalent commands are

```sh
swift test -c release
HYPERBLUR_BENCHMARK=1 swift test -c release --filter DeviceComparisonTests
```

## License

[MIT](LICENSE) for the code. [Separate film credits and licenses](Examples/Glass/Media/FilmCredits.md) apply to the example media.
