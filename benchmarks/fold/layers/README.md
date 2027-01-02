# Three simultaneous backdrop blurs on an M1 iPad

[Results](RESULTS.md) · [Renderer](Stack.swift) · [Metal](Layers.metal) · [Frame loop](Run.swift) · [Data](results) · [Analysis](report.py)

## Workload

A Metal view presents native 2732 × 2048 drawables with a 60 Hz request. Two panning photos alternate behind a scrolling list and a moving highlight. Three translucent panels move and overlap in z order. Each panel samples a different blur of the same current background, with σ32, σ48 and σ72 source pixels. No history, precomputed images, stochastic sampling or reuse of a previous frame's blur. The 600-frame sequence repeats four times per sustained block. Full-frame GPU timestamps include creating the source, filtering and drawing the UI. Presentation timestamps are recorded separately.

This models sibling materials that share an unmodified background. A panel that must blur a previously composited sibling would require a new input. The timings do not represent Apple's system compositor, a single full-frame blur, or a window manager with independent dirty regions. Hardware clocks and screen brightness were left under device control. All plans are created before the first measured submission. The lab retains all comparison resources, so it cannot measure a deployed application's resident memory. The previous [one-texture result](../systems/README.md) is a separate implementation.

## Implementations

- **prior** uses three unmodified HyperBlurMetal plans with ordinary full-resolution output textures. **compact**, **balanced** and **borrow** do the same with compact Fold I, Fold II and the single-scratch path.
- **shared** runs Fold II's balanced intake, area restriction and binomial decimation once. Each radius operates on that shared 16-pixel grid. The final compositor samples their 8-pixel grids directly. This postpones 8-bit rounding until after compositing.
- **priorShared** gives HyperBlurMetal the same optimization. The lab takes tap packets and scales from its actual prepared Swift plans via reflection, shares the first two kernels and uses its own horizontal, vertical and refinement kernels for each field. Only final expansion moves into composition.
- **Over** variants render the background into the drawable. All filters read it before any overlay writes. The final kernel skips pixels outside the panel bounds and blends all overlapping panels in one thread per pixel. This requires a shader-readable and writable non-framebuffer-only target. **priorSharedOver** applies this to the rival too.
- **trimOver** additionally bounds horizontal work to each panel's columns while preserving all rows needed for vertical filtering. Vertical and lift passes run only over guarded rectangles. Offsets retain global grid phase when a panel moves. The clipped schedule is specialized for these on-screen panel geometries. It still allocates full grids.
- **fast** and **trimFastOver** are optional nine-read intake experiments with variance compensation. The [earlier point test](../systems/results/detail.csv) showed that sampler can compromise subpixel registration. The main tests use the full balanced intake.
- **clear** keeps the same background, masks, tints and panel drawing but binds the original input to all three material samplers. It helps characterize the cost of the rest of the scene.

## Measurements

The build uses Xcode 16.4 with optimized Swift and Metal 3.0. The host's second Xcode 26.6 installation provides the Instruments template. All device tests used the same physical iPad Pro 12.9-inch fifth generation with iPadOS 17.5.1.

**Power.** The [Power Profiler](https://developer.apple.com/documentation/Xcode/measuring-your-app-s-power-use-with-power-profiler) recording failed on this OS. The fallback reads selected power-source counters from the paired device via USB. It never initiates pairing. The device was plugged in and charging. On each update, input voltage × input current agrees with input power after unit conversion. Input power less battery charge power agrees with system load. We use these consistency checks to interpret the load units as mW. These fields are device telemetry with inferred scaling, without independent meter calibration.

The field named AccumulatedSystemEnergyConsumed closely tracked USB input including charging in this experiment. For each interior telemetry interval the reported system watts are the difference in AccumulatedSystemLoad divided by the difference in SystemLoadAccumulatorCount and by 1,000. Joules are that average times elapsed device seconds. This integrates measured **whole-device** load, including other processes and display. It is neither an app-only joule counter nor a measurement of battery life. Updates arrived about every 20 s. Discard intervals within one second of either end of the block and those spanning a switch. There are very few independent windows. CPU and GPU timestamps do not enter the power calculation.

**Bandwidth.** The [Instruments GPU bandwidth counters](https://developer.apple.com/documentation/xcode/measuring-the-gpus-use-of-memory-bandwidth) were collected separately to avoid profiler overhead in sustained timing or power. The device describes reads and writes external to the GPU, potentially main memory. Samples cluster during activity. Report arithmetic means of the sampled GB/s readings, weighted by counter sample count. They are GPU-wide sampled rates, not bytes per frame, sustained wall-time traffic, a DRAM-only meter or memory allocation. Higher instantaneous bandwidth can coexist with a shorter GPU workload. The parser matches trace-relative time to logged device wall-clock block starts, dropping 100 ms bins within 600 ms of a transition. Clock agreement is assumed. The counter sequence uses shorter 180-frame blocks with the first photo and the same motion segment for each method.

## Reproduce

Run from benchmarks/fold. Recompute without hardware using Python 3.10+.

```sh
python3 layers/report.py
```

For the complete hardware suite use the [existing signing setup](../README.md), the repository's native HyperBlurMetal package and a paired development iPad. DEVICE is the CoreDevice identifier. TARGET is the same iPad's hardware UDID as printed by xctrace. Keep the display orientation fixed. The app exits when a measurement finishes.

```sh
./run.sh mac tune
./run.sh ipad layercheck
./run.sh ipad tune
python3 -m venv build/telemetry
build/telemetry/bin/pip install pymobiledevice3==11.85.1
export TARGET='paired iPad hardware UDID'
./layers/sustain.sh build/energy
./layers/meters.sh build/meters
./layers/sustain.sh build/finish priorSharedOver trimOver trimOver priorSharedOver
./run.sh ipad demo
```

Use an empty output folder for each new trace. The scripts write to ignored build folders. For replay, extract rows from device through done in each app log, gzip the sustained session CSV files and place them beside their power CSVs under energy and finish. Use check.csv, tune.csv and bandwidth.csv at the top level as in [results](results). Pass that folder to report.py. Logs with device identifiers, signing information and original traces remain outside the saved results.
