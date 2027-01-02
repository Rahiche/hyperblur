# Fold II with one scratch texture

**The product case is a wide SDR blur under a tight texture budget.** On a physical M1 iPad Pro at 2732 × 2048, Fold II used **864 KiB** of dedicated scratch. The leanest existing blur schedule we could inspect required **2,448 KiB** for just its largest simultaneously live pair. That frees **1,584 KiB** even if the older implementation can recycle everything else. An input and output already occupy 44,032 KiB together.

Against the fastest existing method in each of 80 timed blocks, the median reduction was **75% of dedicated scratch**, or **5.27% including the two full-size images**. Median GPU time increased **12.25%** against those winners. This is a real tradeoff for a compositor under memory pressure. It would be hard to justify solely on speed. We measured no battery or system-wide savings.

[Swift encoder](Borrow.swift) · [Metal kernels](Borrow.metal) · [Benchmark](Systems.swift) · [Quality](Detail.swift) · [Motion](Drift.swift) · [Recompute](report.py) · [Measurements](results)

## What changed

The ordinary Fold II pipeline stores a quarter-resolution RGBA16F image, restricts it twice, filters a coarse grid, then reconstructs. For σ28–80 the new schedule uses one private RGBA16F texture of dimensions `(ceil(width/8)+5) × (ceil(height/8)+5)`. The caller supplies a distinct readable and writable BGRA8Unorm destination whose old contents are disposable. Before its final overwrite, two rectangles within that destination temporarily hold coarse and residual values. No extra copy, history or CPU pixel work is needed.

| Dispatch | Reads | Writes |
|---|---|---|
| Balanced tent | Input | Quarter grid in output rectangles |
| Restriction | Rectangles | Scratch at pitch 8 |
| Binomial reduction | Scratch | Pitch 16 in rectangles |
| Horizontal Gaussian | Rectangles | Upper left of scratch |
| Vertical Gaussian | Scratch | Pitch 16 in rectangles |
| Subdivision | Rectangles | Scratch at pitch 8 |
| Expand | Scratch | Whole final output |

For each clamped channel v the two normalized values are `floor(255v)/255` and `fract(255v)`, rounded by the byte texture. Reconstruct with `high + residual/255`. Because reconstruction is linear, two hardware bilinear samples suffice even when neighboring values straddle a carry. The shader clamps against the *logical* rectangle before adding the second rectangle's offset. The CPU retains the [Fold II phase and variance planner](../study/Bridge.swift). Using the destination during its unused lifetime, the split representation, and this particular grid schedule together are the experiment. Reusing storage, fixed-point packing, paired samples and multirate filtering are established techniques.

**Contract.** Both dimensions at least 40, same-size non-overlapping 2D textures, full overwrite, single serial Metal queue with tracked hazards, encoded-space SDR values, clamp borders. The output must support shader reads and writes. Reject overlapping views in a client. No HDR, in-place, partial update or framebuffer-only support. The demo uses ordinary Fold II below σ28. The small allocation applies only to the wide path. The interactive lab can retain comparison textures and previous plans.

## iPad results

12.9-inch fifth-generation iPad Pro, Apple M1 GPU, iPadOS 17.5.1. Xcode 16.4, optimization enabled. Numbers below are medians of 16 block medians per row in milliseconds. The two rival algorithms are native Metal ports as [described in the earlier study](../study/README.md). MPS uses MPSImageGaussianBlur with clamp edges. The local HyperBlurMetal package is called directly. The full logs also cover original Fold, compact Fold, ordinary Fold II and a two-texture alternative.

| Resolution | One texture | HyperBlurMetal | Smol Gaussian | Dual Kawase | MPS | Extra KiB | Smallest existing live pair, KiB |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1280 × 720 | 0.271 | 0.231 | 0.358 | 0.623 | 0.405 | 144 | 432 |
| 1920 × 1080 | 0.523 | 0.465 | 0.827 | 1.280 | 0.820 | 320 | 960 |
| 1179 × 2556 | 0.725 | 0.656 | 1.382 | 1.838 | 1.138 | 528 | 1,408 |
| 2732 × 2048 | 1.336 | 1.232 | 2.043 | 3.378 | 1.976 | 864 | 2,448 |
| 3840 × 2160 | 1.472 | 1.367 | 2.055 | 3.379 | 2.070 | 1,152 | 3,456 |

- The new path beat Smol, Dual and MPS in all 80 matched blocks. Median paired time ratios were 1.47×, 2.44× and 1.50× respectively. Its native-size median block p95 was 1.426 ms. These figures measure the blur alone.
- The fastest baseline was HyperBlurMetal in 52 blocks, compact Fold in 25 and ordinary Fold II in three. All were faster than the new schedule in their winning blocks. Against those winners, dedicated scratch ratios ranged from 3.33× to 6.30×. Even charging competitors only their largest live pair gave 2.67× to 4.46×. At native resolution Smol used 4,336–4,720 KiB of dedicated scratch and Dual used 15,140–15,296 KiB.
- All sizes use actual Metal texture `allocatedSize` including padding. Dedicated scratch sums distinct fields required by one plan, excluding the benchmark's unrelated cached resources. The live pair is a lower bound for that sequence of passes. The input and output are counted once each in inclusive figures. No claim about process memory, physical traffic, driver allocations or internal MPS storage. The two zeros for MPS in the CSV mean unknown. The other implementations could also be redesigned to reuse output storage. The comparison is against the tested versions, and does not establish an inherent lower bound for any algorithm.

## Test design and quality

Five resolutions × eight scenes, with σ28, 40, 56 and 80 rotated across cases, twice in opposite order. This is a balanced subset of the full Cartesian product. Each block warms 18 frames and times 45 new frames for each of nine methods, rotating their order. Both runs together cover **32,400 measured command buffers**. All methods process the same newly rendered BGRA8 input and write a complete BGRA8 result. GPU timestamps exclude planning, generation, presentation, readback and CPU waits. There is one submission per measurement and a completion wait. All thermal-state checks were nominal. Clocks were uncontrolled and the two runs are repetitions on one iPad. Treat absolute times as workload dependent.

Five translated JPEGs, simulated scrolling list rows, moving dots with diagonal lines, and a gradient with a one-pixel black border. A dense separable float Gaussian to ±5σ was evaluated on every row of 128 evenly distributed columns for the first two measured poses in each case. Errors are in 8-bit RGB levels, weighted equally per frame. Temporal error is the mean absolute change of the signed error between the two poses.

| Method | Mean absolute error | Worst sampled error | Temporal error | Worst moving-square centroid error, px |
|---|---:|---:|---:|---:|
| One texture | 0.2612 | 1.122 | 0.2756 | 0.0168 |
| Ordinary Fold II | 0.2619 | 1.122 | 0.2768 | 0.0208 |
| HyperBlurMetal | 0.2658 | 1.453 | 0.2772 | 0.0374 |
| Smol Gaussian | 0.2689 | 1.613 | 0.2789 | 0.1409 |
| Dual Kawase | 2.1875 | 173.170 | 0.4475 | 0.1622 |
| MPS | 0.2670 | 1.414 | 0.2762 | 0.0779 |

Small differences near 0.26 levels offer little evidence of perceptual superiority. Dual's extreme error occurred on the one-pixel black border, where clamping each pyramid level produces a different boundary response from clamping the original image. Avoid extrapolating it to ordinary photographs.

The 10–90 edge width over 128 integer phases was within 0.40% of target for the new method and within 0.52% for every method. The worst aligned change across single-pixel edge moves was one level. A separate quarter-pixel strength sweep from σ12 to 80, with extra probes at 27.999, 28 and 28.001, produced a worst change in signed error of 1.103 levels or less. The demo switches at 28. No perceptual panel has assessed the transition.

The [motion test](results/drift.csv) moves a 63 × 63 premultiplied white square on transparency through 32 placements per strength. An isolated unit pixel would round away at these spreads. The reference is the product of two double-precision Gaussian CDF differences. The largest integrated brightness deviation was 1.44%, including 8-bit tail loss. Alpha matched the white color channel exactly. Three odd sizes, including 41 × 43, produced identical full outputs after different prior contents in scratch and destination. This probes stale reads. A second run on the iPad reproduced the motion log exactly. An [M3 Mac cross-check](results/mac-drift.csv) is provided separately.

### Earlier trials

The [threadgroup implementation](Tile.metal) fuses two passes using a 34 × 34 shared tile and two reusable floating-point fields. It preserved moving bright points better than the nine-read alternative, with at most 0.027 px centroid error versus 0.722 px in the [half-float probe](results/detail.csv). A [direct 8-pixel deposit](results/direct.csv) was slower in the pilot. Its rounded pair locations enforce phase mass, but [position error](results/inspect.csv) reached 0.057 px. The one-texture design beat the tiled version on time in 78 of 80 blocks. The half-float point results belong to the alternatives only.

## Reproduction

From `benchmarks/fold`, Python 3.10+ can check the saved records without an Apple device.

```sh
python3 systems/report.py
python3 study/report.py
python3 verify.py
```

For a full rerun, follow the [local signing instructions](../README.md) and set FIXTURES to the Flutter engine's `flutter/impeller/fixtures` directory containing bay_bridge.jpg, boston.jpg and airplane.jpg. The other two images are in the repo. [Hashes](fixtures.sha256) identify the exact JPEGs used. The script copies the optional test files only to ignored builds. Without them it runs a smaller suite. The full report deliberately requires all five images and the prior package.

```sh
mkdir -p build/repeat
for mode in borrow reverse proof drift; do
    ./run.sh ipad "$mode" > "build/repeat/$mode.log" || break
    tr -d '\r' < "build/repeat/$mode.log" | sed -n '/^device,/,/^done$/p' > "build/repeat/$mode.csv"
done
python3 systems/report.py build/repeat
./run.sh ipad smoke
./run.sh ipad demo
```

Use `./run.sh mac drift` for local validation. Additional exploratory modes are trial, systems, rerun, detail, direct and inspect. In the CSV, block records give dimensions, scene, σ, method, owned bytes, peak adjacent-pair bytes, thermal states before and after, then raw milliseconds. Image rows give the same case, method, frame, mean error, peak, bias, temporal error and maximum difference from the tiled path. The [120-frame smoke test](results/preview.csv) exercises all four drawable modes.

## Commercial decision

A useful next evaluation would integrate the encoder into a real compositor with recyclable surfaces and test several devices. Compare against the incumbent with the same output-reuse permission. Measure peak resident bytes for overlapping surfaces, off-chip traffic, energy per frame and missed frame deadlines at the same brightness and refresh rate. A smaller allocation does not imply fewer bytes moved. Extra reads for the residual could offset energy gains. There is no evidence here about Apple's internal implementation, a fleet-wide saving, exclusive IP or willingness to license.
