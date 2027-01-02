# Fold Lab

**[Sustained multilayer rendering](layers/RESULTS.md)** · Choose Layers to compare three moving backdrop materials at 60 Hz. The [measurement notes](layers/README.md) cover system power, GPU bandwidth and presentation timing.

**[Systems study and iPad measurements](systems/README.md)** · Fold II now uses one scratch texture at σ28–80 in the demo.

**[Fold II against Smol Gaussian and Dual Kawase](study/README.md).** The interactive app now runs Fold II. The original Fold measurements and controls remain below.

An iPad experiment for animating a uniform Gaussian-like blur over **σ12–80 source pixels**. It runs independently of Flutter. Its main idea is to fold the next sampling grid into the current kernel before switching grids. It reads every source pixel, uses no history or random samples, and keeps a single blur field per stage.

**Recommendation.** Try Fold when the strength changes continuously. On this M1 iPad Pro, it used 26–38% less median GPU time than full-resolution MPS at native resolution. The existing HyperBlurMetal uniform filter was faster at σ12–40 and competitive above that. Fold's largest edge-error change in a strength sweep was slightly smaller. Keep the existing filter for fixed-strength work where it wins.

## Try it

Open **Fold Lab** on the iPad. Drag the divider in Reveal. Choose Test to see fine stripes, an edge and a bright dot. Pause the scene and tap Sweep to isolate changes caused by strength. Move the slider to resume manual control. Compare puts Smol Gaussian, Dual Kawase, Fold I or MPS on the left and Fold II on the right. Live GPU time includes generating the scene and, in Compare, running both blurs.

From this directory with Xcode 16.4 and the Metal compiler, on an Apple silicon Mac with macOS 14 or later, run

```sh
python3 verify.py                     # check saved measurements, Python 3.10+
mkdir -p build
swiftc -O Plan.swift checks/PlanTests.swift -o build/check && build/check
./run.sh mac quick                    # 12 measured frames per method
./run.sh mac bench | tee build/times.log
./run.sh mac quality | tee build/quality.log
python3 verify.py build/times.log build/quality.log
```

For an already paired iPad running iPadOS 17 or later, use an existing wildcard development profile covering the device, an Apple Development identity and a unique matching team. Set SIGN_IDENTITY if needed. The script signs locally, installs only `org.hyperblur.FoldLab` and launches it. It does not provision accounts. The interactive app is the default launch mode. Automated runs exit on completion.

```sh
xcrun devicectl list devices
export DEVICE='your iPad identifier'
export PROFILE='/absolute/path/to/wildcard.mobileprovision'
./run.sh ipad smoke                   # 180 drawable frames including Layers
./run.sh ipad bench
./run.sh ipad quality
python3 verify.py build/ipad/bench.log build/ipad/quality.log
./run.sh ipad demo
```

Both targets use the project's Tokyo and Alps photos. The script detects the local uniform package under `native/HyperBlurMetal` and builds its actual Swift and Metal files into the comparison. Use `PRIOR=0` to omit it. Fold has no dependency on that package. The recorded comparison used the tested copy of HyperBlur.swift and HyperBlur.metal with SHA-256 prefixes `685bae44ac6161d5` and `ef856e42bd7a2a28`.

## How the original Fold works

The [planner](Plan.swift) sends a 2,064-byte packet to the [Metal kernels](Fold.metal). The [workspace](Engine.swift) reuses private textures on one serial queue. The GUI caches the current plan. Measured CPU plan construction took 14.6 µs median and 19.9 µs p95 in the first iPad run, excluding encoding.

* **Established pieces.** A dense tent at stride four, then a binomial filter at stride two, deposit the input onto knots eight pixels apart. This front end follows HyperBlurMetal. The two filters contribute 14.75 px² per axis. Adjacent coefficients share linear sampler reads. Gaussian moment fitting, spline subdivision and polyphase filtering are established techniques.
* **Experimental combination.** For each of four fractional centers, solve two exponential tilt parameters to match mean and variance after truncation. A smooth tail cutoff brings new taps in at zero weight. The variance budget debits intake, the reconstruction averaged over pixel phases, and any restriction to a coarser grid. At narrow strengths, subdivide to a four-pixel grid and fade the even-knot correction out over σ18–24.
* **Change the input grid.** Over σ32–40, expand the future 32-pixel filter back onto the 8-pixel lattice on the CPU. For phase p and coarse tap j, deposit its weight through the 13-entry mask centered at 4j − p. The mask is four length-four boxes convolved together, normalized and centered, with variance five in 8-pixel cells squared. Mix those rows with the fine rows using smoothstep, then pair adjacent entries. At 40 the GPU can apply the mask once and run much shorter rows on the smaller input. This factorization agrees in ideal arithmetic. Half precision and sampler rounding introduce residual differences.
* **Change the output grid.** Over σ40–52, fold the average of the two neighboring even rows into each odd row. At 52 the odd knots are exactly linear predictions in the model, so skip them and double the output spacing. Full-size expansion always costs one bilinear lookup per pixel. The planner compensates for the extra 32 px² of phase-averaged variance as the prediction fades in.

The hypothesis is that factoring the same operator on either side of a grid change can avoid visible pops without rendering two complete blur levels. This is a prototype. The expense peaks just before σ40 because the expanded fine rows are long.

## Original Fold measurements

Physical 12.9-inch iPad Pro (5th generation), M1 GPU, iPadOS 17.5.1. Median GPU milliseconds per 2732 × 2048 image. Each pair is [first run](results/ipad-bench.csv) / [repeat](results/ipad-repeat.csv).

| σ | Fold | MPS Gaussian | HyperBlurMetal |
|---:|---:|---:|---:|
| 12 | 1.296 / 1.331 | 2.098 / 2.106 | 1.209 / 1.240 |
| 24 | 1.338 / 1.323 | 1.999 / 1.990 | 1.171 / 1.147 |
| 36 | 1.498 / 1.458 | 2.029 / 2.026 | 1.245 / 1.202 |
| 40 | 1.237 / 1.281 | 1.960 / 1.972 | 1.172 / 1.207 |
| 52 | 1.199 / 1.246 | 1.934 / 1.947 | 1.202 / 1.241 |
| 64 | 1.275 / 1.211 | 1.902 / 1.894 | 1.258 / 1.188 |
| 80 | 1.260 / 1.230 | 1.965 / 1.962 | 1.262 / 1.225 |

At 1080p and σ64, Fold took 0.492 / 0.488 ms and MPS took 0.747 / 0.750 ms. The [M3 Mac run](results/mac-bench.csv) was more variable. Fold lost to MPS in four of 14 Mac cases, including σ36 at iPad resolution. There is no general speed guarantee.

[Timing protocol](Bench.swift) uses optimized builds. Each round makes one translated opaque BGRA8 image and gives each method that same source and the same full-sized BGRA8 destination, using clamped borders. Each method rebuilds all intermediate pixels every round. A central step's 10–90% width divided by 2.563103 estimates effective sigma. MPS gets up to three calibration attempts. Measured iPad spreads were within 0.55% of target. At σ80 the timed MPS argument was 80.411. Quality tests and the GUI use nominal sigma throughout.

Each row uses 16 warm-ups then 80 measured poses per method, rotating starting positions and reversing order every four rounds. Timings span GPU start to end of one blur command buffer, including expansion. Serial waits separate submissions. Source preparation, prebuilt plans, CPU encoding, waits, readback and display are outside this interval. No samples were removed. Nearest-rank medians and p95, raw samples, thermal state and measured spreads are recorded. Display FPS, energy and concurrent workloads remain untested.

## Motion and accuracy

[Tests](Quality.swift) · [iPad measurements](results/ipad-quality.csv) · [Mac measurements](results/mac-quality.csv)

* On the iPad, a quarter-pixel step edge moved through 32 pixels at seven strengths. Across 129 poses, peak absolute Fold edge error was **1.012/255** against a normalized discrete Gaussian. The largest frame-to-frame change in that error was 1.060/255. A translating eight-pixel comb never changed code in the monitored interior. Opaque alpha stayed 255.
* For a stationary subpixel edge, sweeping σ12–80 in 0.25 increments gave maximum changes in error of **1.140 / 1.621 / 1.266** codes for Fold / MPS / HyperBlurMetal. Probes 0.001 either side of Fold's switches stayed within 1.002 codes for Fold. The [CPU check](checks/PlanTests.swift) expands the actual float tap packets across 32 phases at 6,801 strengths. Maximum phase-averaged sigma error in that model was 0.0000024 px. It excludes hardware quantization.
* A single white point moved through 32 integer phase pairs at each strength. Half-float output preserves faint tails. Worst Fold errors were **0.693% in energy, 0.070 px in centroid, 0.614% in half-L1 kernel error and 0.410% in radial RMS spread**. These are sampled phases, with the point well inside the image. A single point can disappear at 8-bit output.
* Against a separate full-resolution, clamped, separable float Gaussian truncated at 5σ, the mean absolute RGB error over two 769 × 513 photo crops and seven strengths was 0.255 codes for Fold, 0.257 for MPS and 0.256 for prior. Worst channel errors were 1.37, 1.00 and 1.47 respectively. These are two scenes in stored color space. Motion tests measure particular stimuli and cannot guarantee imperceptible flicker.

**Precision tradeoff.** The compact variant packs the first reduction in RGB10A2. It saved 1.38 MiB of grid storage at native size and a little GPU time, but raised worst point-energy error to 1.82%. The demo keeps RGBA16F throughout the grids (9.125 MiB allocated at native size). Compact is for opaque content. This study did not validate transparent, HDR or color-managed workflows.

The CSVs are tagged records. `time` gives size, sigma, method, median and p95 milliseconds, grid bytes for Fold variants (zero means unreported), and thermal state. `samples` carries the matching durations in pose order. `spread` gives sigma, method, argument and effective sigma. `motion` reports edge peak, residual change, comb change and alpha deficit. `sweep` gives peak residual change and its sigma. `point` gives maximum absolute mass error, centroid displacement, half-L1 and fractional spread error. `photo` gives mean absolute, peak absolute and signed mean error.
