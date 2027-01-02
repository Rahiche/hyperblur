# Rerun the ImageJ and CPU blur comparison

[Results and measurements](../../../results/cpu-rematch) · [Native C API](../../../../native/cpu) · [Previous contender protocol](../contenders) · [Intel, AMD and Arm comparison](../dispatch)

For the newer Precise mode and the zero-loss comparison with ImageJ, see the [precision study](../precision).

This study compares the earlier three-mode native library with every configuration from the earlier 300-photo contender study. It also includes the compiled Blender adapter and OpenCV controls from the dispatch study. All timings are new. The source, error and binary comparisons with the two older studies are untimed checks.

## Methods

[compete.py](compete.py) extends the [previous runner](../contenders/bench.py). The ImageJ, Rust, FFmpeg, CImg and specialized AVX2 implementations and clocks are unchanged. The [original adapters and timing boundaries](../contenders#implementations-and-timing-boundaries) describe each call. This is the decoded 1344 × 864 workload. Each method returns a full-size byte image. The target is a Gaussian in the supplied RGB code values. The photos are opaque.

| Record name | What ran |
|---|---|
| `hb` | Current default, via `hyperblur_plan_create` and `hyperblur_apply`, reusing one plan per strength. Grid spacings 4, 8, 8, 16 and 16 at σ16, 32, 48, 64 and 96. |
| `throughput` | Optional `HYPERBLUR_FAST` via `hyperblur_plan_create_ex`. At σ48 the input and output grids both change to 16. At σ96 only the output spacing changes to 32. The three duplicated settings help assess timing variability. |
| `fitted` | Former default, now `HYPERBLUR_FITTED`, measured alongside the new modes. |
| `areaTxU` | All 27 strength and grid combinations of the earlier [fixed-size AVX2/FMA implementation](../contenders/pyramid.cpp). T is the reduction factor and U is the reconstruction spacing. This separately compiled code provided the algorithm for the new HyperBlur paths. It retains all intermediate reconstruction rows and assumes divisible dimensions. The library streams two rows and handles arbitrary strides, shapes and in-place operation. |
| `imagej`, `imagej-tight` | ImageJ 1.54p [GaussianBlur on ColorProcessor](../contenders/PhotoBlur.java), accuracy 0.002 and 0.0002, including float conversion and RGB packing. Java times exclude JVM startup and moving pixels between Java and Python. Each process warms both settings and uses one ImageJ thread, one active JVM processor, serial GC and blocking compilation. |
| `qT`, `mT` | OpenCV area reduction, reduced Gaussian and linear enlargement. Padded float processing for q, repeated byte halving for m. Includes the original q16 and additional q8 setting at σ48. |
| `blender-native` | [Blender 5.4 downsampled Fast Gaussian](../blender), isolated CPU loops with radius 3σ, compiled byte-to-float conversion and rounded byte output. The application and compositor graph are excluded. |
| `fast`, `next`, `stack`, `boxes` | Rust libblur 0.24.5, respectively Fast Gaussian, Fast Gaussian Next, stack blur and three-box Gaussian. Single-threaded with native SIMD. The raw name `fast` belongs to libblur. |
| `ff1`, `ff6`, `vyv` | FFmpeg gblur with one or six steps and CImg Young–van Vliet recursion. Prepared three-plane input. CImg gets free conversion to and from float. |

Image decoding, scoring, plan creation, copying fresh inputs for in-place filters and disk I/O stay outside timings. The packed algorithms receive the same BGRA8 layout. ImageJ sees packed RGB integers and the planar methods receive the same channel values. Each library keeps its effective edge behavior, requesting clamp when offered. Border errors count. Results cover single-threaded filtering, excluding JPEG latency, HDR, compositing and GPU rendering.

## Frozen design

- The deterministic [manifest](../../../results/cpu-photos/manifest.csv) has 30 calibration and 300 held-out photos, all distinct. The runner verifies the DIV2K ZIP, each source PNG and each cropped Q95 JPEG by SHA-256. The split is unchanged, including images used in prior studies.
- [lineup.py](lineup.py) fixes all 103 combinations before scoring. The earlier study screened some AVX2 settings out after calibration. This run keeps them all to expose close calls and faster low-quality cases. Neither timing nor error on evaluation photos can remove a method.
- [bench.py](../contenders/bench.py) warms each process and times two shuffled repetitions on calibration and three on evaluation. The seed is 721223 plus the manifest index. Four processes pin to distinct physical guest cores. OpenCV, BLAS and each request use one CPU thread with OpenCL off. A 15-image control repeats all methods on one worker at σ16 and σ64.
- [duel.py](duel.py) then runs the two area modes and all specialized grids with only one worker active. Every fifth evaluation photo gives 60 paired observations at each strength. It prebinds arguments, shares input and output addresses and uses one discarded sweep and nine shuffled trials per image and strength. The seed is 840193 plus the manifest index. This check excludes Java, other competitors and scoring, so absolute times may differ. It never contributes to the main rankings.
- Untimed checks compare all four output channels of both current area modes with the corresponding fixed-size grids at every pixel of every held-out frame. Separate [whole-frame FP64 tests](../contenders/check_area.py) verify each of the 27 specialized grids on a diagnostic input. The Blender probes refer back to the [prior Intel checks](../../../results/cpu-dispatch/intel/probes.json.gz), an indirect cross-check against an executable-validated adapter.

## Quality and ranking

The [reference computation](../run.py) evaluates a double-precision clamped Gaussian at approximately 24,000 positions per image including the outer edges. Each sample uses the full separable kernel truncated at five sigma. It compares RGB before any rounding of the reference. PSNR, p99 absolute channel error, maximum error and edge RMSE measure closeness to that reference. They do not measure subjective appearance.

[results.py](results.py) reuses the [original scoring functions](../contenders/analyze.py). A strict comparison needs both calibration and evaluation to pass all of the following.

- Mean absolute relative blur-width error ≤3% and worst ≤5% for both methods across horizontal and vertical 10–90% step measurements at eight offsets.
- Magnitude of the median signed PSNR gap ≤0.5 dB and 90th percentile absolute PSNR gap ≤1.5 dB.
- Median absolute gaps in p99 error and edge RMSE each ≤0.25 byte.

A second, directional test applies those limits to the rival's signed losses only, so a more accurate rival remains eligible. The separate per-image test uses absolute gaps of at most 0.5 dB, 0.25 byte in p99 and 0.25 byte in edge RMSE on that photo. A stricter count halves the PSNR tolerance. None of the photo filters removes observations from the overall timings.

The tables report reference implementations separately for the new default, optional fast, previous fitted and ImageJ. A paired ratio divides the other method's time by the chosen reference method's time **on the same photo**, then takes the median. Above 1 favors the reference method. Intervals are 95% percentile limits using 4,000 paired photo bootstrap draws with seed 651079. They measure variation over photos in this session. One VM and many comparisons limit any inference about small leads or different hardware.

### Choosing a winner

[Rankings](../../../results/cpu-rematch/rankings.csv) keep four separate comparison targets. `hb`, `throughput`, `fitted` and `imagej` each set their own quality level against the same FP64 Gaussian. The primary target is the new default. To test whether the answer changes with the definition of quality, read the rows for the other targets.

- `strict` applies the two-sided aggregate limits. `atleast` also allows higher accuracy. `all_photos` requires the strict aggregate match plus every calibration and every held-out photo meeting all three individual tolerances.
- `cal_pick` chooses the lowest median time among qualifying settings using calibration alone. `pick_test_ms` and `pick_passed` give its held-out result. `test_fastest` is the observed minimum among settings passing both splits. This last statistic is exploratory and can favor noise. Counts include the comparison target itself if its widths pass. Blank entries mean there was no qualifying method.
- `library` covers the three public modes, `specialized` the fixed-size AVX2 grids, and `third_party` the other libraries. `all` pools the groups. At strengths where the two area modes use identical grids, only default enters the ranking unless fast is the comparison target. All repeats are still reported in the pair files.
- Rank is by median milliseconds, with paired time ratios and per-photo win counts reported separately. A small median lead need not be stable on another CPU, at a different load or even in the single-worker control.

## Verification and replay

Run from the repository root. The first two commands use the Python standard library. For the third command or a historical replay, first [restore the measured source revision](../precision#earlier-library-revision) in a temporary copy. The third command also recomputes every confidence interval with NumPy installed.

```sh
python3 benchmarks/cpu/photos/rematch/results.py
python3 benchmarks/cpu/photos/rematch/chart.py
python3 benchmarks/cpu/photos/rematch/results.py --check-sources --bootstrap
```

For a fresh measurement, use a Linux x86-64 AVX2/FMA CPU with four physical cores, Clang 19, CMake, Ninja, OpenJDK 21, Rust 1.92, Python 3.13, curl and the FFmpeg development libraries. See the [version details](../contenders#replay-on-a-compatible-linux-x86-64-cpu) and [Blender build and license](../blender). Download the [DIV2K training archive](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) outside the repository. Third-party code is downloaded and built only in the external work directory. No third-party libraries are linked into HyperBlur.

```sh
p=benchmarks/cpu/photos
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r "$p/requirements.txt" JPype1==1.8.1
bash "$p/rematch/run.sh" /path/to/DIV2K_train_HR.zip "$work"
```

[run.sh](run.sh) builds the actual library and adapters, runs the experiments and produces files in the new results directory. Its final verification checks reproduced control errors and flags changes to the measured configuration. The archived raw CSV and JSON files use gzip compression where helpful.
