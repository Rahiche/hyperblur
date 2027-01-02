# Glass Harbor 120

Build and run [Glass Harbor 120](Source), select **Light Run**, keep **120** selected and tap **1×** for double speed. Try the same scene with **60** selected. On the built-in display of the test Mac, the ceiling is 60 Hz. The [half-speed comparison](Compare-half-speed.mp4) plays the same crop at 30 fps on the left and 60 fps on the right to make the difference visible there. The [full-speed export](LightRun-120.mp4) has 1,200 distinct 1920×1080 frames in ten seconds, sampled offscreen in fixed steps. Playback depends on the player and screen.

[Explore each frame interval](Pacing.html) · [Open Xcode](Source/Examples/Glass/GlassHarbor.xcodeproj) · [Build and test instructions](Source/Examples/Glass/README.md)

## Physical iPhone 16 Pro · iOS 18.3

In the first 24-bubble HyperBlur segment requesting 120 fps, frame delivery changed from **109.56 to 119.98 fps** after moving the readout to a worker. The earlier spikes recurred about every 0.18 seconds. The readout still updates that frequently. The bright streaks also received a small edge adjustment between runs. These are separate Firebase Test Lab sessions of the same model, so conditions may differ.

| Target | Filter | Bubbles | Displayed fps | p50 gap | p95 gap | Longest gap |
|---:|---|---:|---:|---:|---:|---:|
| 60 | HyperBlur | 24 | 59.89 | 16.669 | 16.670 | 33.339 |
| 120 | HyperBlur | 24 | 119.98 | 8.335 | 8.335 | 8.341 |
| 120 | MPS | 24 | 119.98 | 8.335 | 8.335 | 8.341 |
| 120 | HyperBlur | 100 | 119.98 | 8.335 | 8.335 | 8.341 |
| 120 | MPS | 100 | 119.98 | 8.335 | 8.335 | 8.340 |
| 120 | HyperBlur | 24 | 119.98 | 8.335 | 8.335 | 8.341 |

[Device timestamps](Measurements/iPhone.csv) · [Earlier run](Measurements/iPhone-before.csv)

## Apple M3 · macOS 26.3 · 60 Hz

| Target | Filter | Bubbles | Displayed fps | p50 gap | p95 gap | Longest gap |
|---:|---|---:|---:|---:|---:|---:|
| 60 | HyperBlur | 24 | 59.80 | 16.667 | 16.671 | 33.333 |
| 120 | HyperBlur | 24 | 60.00 | 16.667 | 16.671 | 16.671 |
| 120 | MPS | 24 | 59.80 | 16.667 | 16.670 | 33.333 |
| 120 | HyperBlur | 100 | 60.00 | 16.667 | 16.671 | 16.671 |
| 120 | MPS | 100 | 60.00 | 16.667 | 16.671 | 16.672 |
| 120 | HyperBlur | 24 | 60.00 | 16.667 | 16.671 | 16.671 |

[Mac timestamps](Measurements/Mac.csv) · [Earlier run](Measurements/Mac-before.csv)

## Method

Each row covers one five-second measurement after a one-second warmup, in the order shown. The final row repeats the 24-bubble test. We measured each filter independently at strength 32 with no video encoding or paired A/B mode. Light Run generates and blurs a fresh 1920×1080 texture for every draw, including with 100 bubbles. Both filters share the same scene, clamped full-resolution BGRA textures, bubble animation and glass shader. The presented view was 1355×762 on the phone and 1920×1033 on the Mac.

Displayed fps equals the number of intervals divided by elapsed time between the first and last positive [Metal presentation timestamps](https://developer.apple.com/documentation/metal/mtldrawable/presentedtime). All gaps are milliseconds, with nearest-rank p95. A target of 120 fps allows 8.33 ms per frame. A requested rate can differ from the measured rate. Short test windows do not establish long-term thermal performance or maximum throughput. The [ProMotion configuration](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) is enabled in this iOS build.

## Separate offscreen check on M3

600 frames per load after 60 warmups. The GPU timings cover scene generation, HyperBlur and glass in one command buffer. The elapsed times include encoding commands, CPU scene setup and waiting for the GPU. The offscreen test excludes display, the live readout, readback and video encoding. All values are milliseconds.

| Workload | Median GPU | p95 GPU | Median elapsed | p95 elapsed | Max elapsed |
|---|---:|---:|---:|---:|---:|
| [24 bubbles](Measurements/mac-GPU-24.csv) | 1.271 | 2.564 | 1.669 | 3.407 | 4.578 |
| [100 bubbles](Measurements/mac-GPU-100.csv) | 1.334 | 2.688 | 1.735 | 3.450 | 4.598 |

The two 24 fps movie excerpts remain available in the app. See [FilmCredits.md](FilmCredits.md) for credits. Neither film is used in Light Run or its exports.
