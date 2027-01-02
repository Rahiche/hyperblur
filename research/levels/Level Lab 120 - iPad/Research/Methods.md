## Physical device protocol

A 12.9-inch iPad Pro (5th generation) with Apple M1, iPadOS 17.5.1 and ProMotion was connected by cable to the build Mac. The tablet reported nominal thermal state at the recorded checkpoints. The charge readings varied between 5% and 10% while plugged in. No debugger or movie recorder was active in the command-timing benchmark. The session represents one device and one software stack. Uncontrolled clock rate and power management can shift absolute times.

### First separate three effects

1. **Interpolation precision.** Test seven at each bit count and six at each bit count. The six-at-12 control violates the original error contract and is included only to isolate numerical precision. Changing bits while holding the level count fixed changed the median full-frame time by less than 0.1% at six measured resolutions and grid settings, for each of the two depths. Changing how many images are built is the substantial intervention.
2. **Kernel count.** Compare six at 13 bits with four using the certified table. Hold the horizontal read strategy constant. A four-read decoder is more expensive per output pixel. Its construction cost is lower per grid cell. Vary both areas independently.
3. **Implementation.** Horizontal sharing uses one set of 19 input samples for every level required at that pixel. Each level still gets its own accumulator, weights and vertical pass. This optimization also works with six and seven levels, so all three receive it in the matched test. A second alternative recomputes halo rows into 16 × 34 threadgroup storage and performs the vertical pass locally. It trades overlapping work for eliminating the large horizontal texture.

### Data collection and pairing

The app issues one command at a time and waits for completion after submission. It records Metal GPU start and end timestamps. The build stage uses a prepared, shared input grid for each pose. Full work includes animating the photographs, shrinking to an FP32 grid, both filter passes, spatial interpolation, mixing and a BGRA8 output. It excludes screen presentation, CPU encoding, video decoding and the interactive overlay. Use the live app for actual display rates. The shaders use identical clamped spatial rules. Each common-grid query reads two or four fields. The main runs use explicit FP32 spatial interpolation. The sampler control in the storage experiment uses hardware bilinear filtering. The source images are two 1376 × 768 project assets, rendered with a moving crop and crossfade. The 4K figure describes output texture dimensions. The GPU's approximate arithmetic, screen output and image assets are outside the idealized mathematical proof.

Every comparison uses the same sequence of poses for all eight methods. A cyclically shifted order alternates offsets around the start so each method appears equally in each slot. The reverse launch reverses order, grids and stages. Eight warm-up rounds precede each grid and stage. Each of the two initial experiments has 48 rounds per launch. Each holdout has 32 per launch. Every measured cell therefore has 96 or 64 observations per method. CSV checks require positive durations, valid order, full slot balance and complete paired rows. The intervals in [contrasts.csv](contrasts.csv) resample full eight-pose cycles separately by launch with a fixed seed, 3,000 draws. These conditional intervals measure short-run variability only. The percent changes are ratios of medians. Paired differences are medians of within-pose savings. The two statistics need not agree exactly.

A stored FP32 texture array and equally deep horizontal scratch array are allocated for each depth in the benchmark. The tiled variant does not reference the scratch array. The reported tile allocation is what that path needs, while the comparison harness keeps all three depths and intermediates resident. Metal allocation sizes include alignment. The lookup entry counts payload only. Neither allocation metric gives the application's total memory footprint.

### Reproduce the proof and the device runs

From this Research directory run the following with Python 3 and assertions enabled. The two certificate checkers need only the standard library. The tested tables are provided. To rebuild the candidates in a copy use propose.py with NumPy and SciPy. The LP solver may select different optima. Revalidate changed candidates, and update the embedded tables whenever changing bank.csv.

```sh
python3 verify.py
python3 independent.py
python3 analyze.py
python3 holdout.py
python3 recheck.py
python3 storage.py
```

For the saved timings, [Source](Source/LevelLab.xcodeproj) contains the second, matched executable. Use Xcode 16.4 or a compatible version, select the iOS scheme and a development team, and install in Release. To reproduce the initial factorial experiment use a scratch copy with Source/App replaced by FirstBuild. Use [Half](Half/LevelLab.xcodeproj) for halfA through halfD with 32 rounds and the grids in [the plan](halfplan.md), reversing order in B and D. The benchmark app and the interactive Level Probe use the same bundle identifier. Install the interactive project last. For a fresh run, export DEVICE with the identifier from xcrun devicectl list devices and use a unique name. From the parent folder, after installing the appropriate benchmark binary, run a fresh command of the following form. The arguments specify name, reverse flag, output width, grid list and rounds.

```sh
./research.sh freshA 0 1920 480,1040,1200,1360 48
./research.sh freshB 1 1920 1360,1200,1040,480 48
```

[Results](Results) holds the original command timestamps, texture sizes, thermal logs and output comparisons. fwd and rev are 1080p factorial runs. uhd and uhdrev are 4K factorial runs. matchedA and matchedB are optimized 1080p runs. matchedU and matchedV are optimized 4K runs. holdA through holdD are the [frozen holdout](prediction.md). A separate [live project](../Live/Source/LevelLab.xcodeproj) compares four with six in the same interactive scene. In the live logs, levels=4 with bits=0 identifies the signed table. It does not mean zero precision. The six-field path uses 13-bit interpolation.

### Where these timings apply

A timing advantage in a deliberately stressed app is not a general throughput result. The renderer builds every level for every frame. A workload that reuses images, uses a fixed blur, has a smaller grid, or uses lower-precision hardware sampling can give a different ranking. The 19 taps, four residue classes and variance range are essential to the numerical theorem. The stored tables include negative cases and slower GPU variants. Check the filter and pixel model before applying these bounds to another renderer.

### Further work on the physical iPad

Use the tethered ProMotion iPad as the first local target whenever it is connected, paired and unlocked. Confirm nominal thermal state and a stable charge before long runs. Keep the foreground app awake only during use. Repeat across power levels with a separate powered connection and include a second device before recommending defaults. Precommit workload ranges, the decision rule, tolerances and session duration. Retain all failed cases. Recheck small grids with changing scenes, single-pixel highlights, ramps, diagonals, saturated channels and temporal transitions. Compare a cached or sparse alternative when queries are coherent, and measure full-app frame time and energy separately. An independent proof audit and a comparison to prior filter-basis and approximation-width results remain open.

The offline report can be regenerated by running publish.py with Python Markdown installed after regenerating the CSV files. The chart uses the frozen predictor and paired medians. The renderer and measurements use local files only.
