# HyperBlurMetal 0.1.0 release checks

[Public repository](https://github.com/Rahiche/HyperBlurMetal) · [Release](https://github.com/Rahiche/HyperBlurMetal/releases/tag/0.1.0) · [Tagged source](https://github.com/Rahiche/HyperBlurMetal/tree/0.1.0) · [Local source](HyperBlurMetal)

- Release commit `6853dc0dd0836cb406c7e1bf4350ff2d10b29387`. Both main and the annotated tag resolved to it at release. Anonymous requests returned HTTP 200 for the public repository, release and tagged commit. GitHub detected MIT. The GitHub source archive, local source folder and local ZIP contain the same eight reviewed files. Local ZIP SHA-256 is `b7d9680bc5163e861f25d6b5d2e3b21ecd67ac608c871677371ef5c9c88a920f`.
- Swift 6.1.2, Xcode 16.4, macOS 26.3, 10-core Apple M3. Built Release with iOS 18.5 SDK for arm64 devices and simulator. A new Xcode consumer resolved GitHub version 0.1.0 and compiled the README renderer for iOS 15+, producing the package's default.metallib.
- All five correctness tests passed on macOS and iOS 18.5 simulator. Simulator uses exact uniform threadgroups, since it does not expose the required hardware family. The hardware timing test was intentionally skipped in the simulator. All six tests passed on the Mac with timing enabled.
- Imported the package via a local SwiftPM dependency. Compared outputs with the original Metal Lab implementation for sizes 13×7, 641×353, 1920×1080 and 3840×2160 and strengths 12, 16, 23.75, 24, 32, 64 and 80. All 28 cases were byte-identical across 296,642,192 BGRA bytes. This includes synthetic translucent texture detail, sharp steps and bright borders.
- A separate fresh SwiftPM consumer fetched version 0.1.0 from GitHub with the dependency cache disabled, compiled and executed the README example. A reused plan produced the expected 82 px edge transition at both x=960 and x=997 on 1921×1081 textures at strength 32.

## Timing scope

Recomputed from [Metal Lab's saved CSVs](MetalLab/results) on the same M3, pooling six launches and 720 samples per method at each setting. At 4K and strength 32 the median GPU times were 0.886 ms for HyperBlur, 1.123 ms for MPS and 2.834 ms for Core Image. HyperBlur saved 0.237 ms versus MPS. Across 1080p and 4K at 16, 32 and 64 it used 19.8–28.2% less median GPU time than MPS and 65.0–73.6% less than GPU Core Image. With a fresh pan and full-size wipe included the respective savings were 8.0–20.7% and 42.7–54.8%. These are GPU workload timings. End-to-end app speed and physical iPhone performance remain unmeasured.

The public package contains a smaller opt-in hardware comparison, separate from the original lab protocol. See [the README](HyperBlurMetal/README.md) for the device instructions.
