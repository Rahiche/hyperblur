# HyperBlur Precise against ImageJ

[Measured results and raw data](../../../results/cpu-precision) · [Native C API](../../../../native/cpu) · [Previous lineup](../rematch) · [Third-party adapters](../contenders#implementations-and-timing-boundaries)

This study asks whether a **single fixed mode** can equal or improve on ImageJ on **each** photo at σ16, 32, 48, 64 and 96. The test is directional. A higher-quality result stays eligible. We also report how the winner changes under the earlier tolerance rules.

## Filter and workload

- [Precision](../../../../native/cpu/src/precision.cpp) projects the input onto a grid with spacing `floor(sigma / 4)`, samples the Gaussian at knots and reconstructs with eight weights per phase. It rounds once at output. At a clamped edge, a large fraction of the weight can land on a single source value. When the boundary prediction lies within 0.001 byte of a half-integer, the filter recomputes that channel from the source using a separable FP64 kernel. This threshold is a heuristic. The correction is part of the timed public API and uses no reference image.
- An initial implementation lacked the perimeter refinement. Local tests showed rare rounding differences near half-integers. We fixed the threshold before inspecting held-out scores, then repeated the complete comparison on the same VM. Only the second session supplies the main tables and ranks. The [separate boundary comparison](../../../results/cpu-precision/initial/comparison.csv) also reports the preliminary measurements. This is a rerun of an existing evaluation set, with no new photos held back for replication.
- The [manifest](../../../results/cpu-photos/manifest.csv) uses seed 431706 to choose 330 distinct DIV2K training photos. Indices 0–29 are calibration, 30–329 are evaluation. Verify the public ZIP, each original and each center crop re-encoded as quality-95 JPEG by SHA-256. Every method receives the same decoded 1344 × 864 opaque pixels. Scores are computed in RGB code values without alpha. No codecs are timed.
- [policy.py](policy.py) adds `precise` to every [previous configuration](../rematch#methods). This includes three other HyperBlur modes, two ImageJ 1.54p settings, OpenCV pyramids, the pinned Blender 5.4 CPU algorithm in a serial adapter, 27 fixed-grid AVX2 combinations, libblur, FFmpeg and CImg. ImageJ uses the real Java ColorProcessor at accuracy 0.002 (`imagej`) and 0.0002 (`imagej-tight`). The latter is a separately scored, harder target.
- [benchmark.py](benchmark.py) checks the deployed `precise-avx2-fma` backend and calls the C ABI. Plans are reused. Each call runs on one CPU thread. Four workers occupy distinct physical cores, with one worker for the extra σ16 and σ64 control on 15 evaluation photos. Each worker warms the JVM for 16 calls and runs an untimed sweep of all methods. Strength and method order are shuffled with seed 721223 plus the photo index. Use two trials for calibration and three for evaluation and the control. Report the median per photo. Timings exclude setup, scoring, JVM startup, interprocess work and application startup. ImageJ's internal float conversions and byte packing are timed. See [timing details](../contenders#implementations-and-timing-boundaries) for planar input and conversion advantages given to some alternatives.
- [run.sh](run.sh) makes one mechanical change to the inherited timing script in external build storage. It keeps the four floating-point quality values at full precision. Durations and step widths retain five decimal places. The verification checks all 30,900 pre-existing held-out configurations against the archived scores at their original precision.

## Quality tests

1. All methods use the same [direct FP64 reference](../run.py), a normalized discrete Gaussian truncated at ±5σ with replicated boundary pixels. Evaluate every seventh row and column at a photo-dependent phase, plus both endpoints on both axes. Compute PSNR, the 99th percentile of absolute channel error, maximum absolute channel error and RMSE on the concatenation of both outer rows and both outer columns. Corners occur twice in the boundary metric.
2. Use eight step offsets on both axes. Require ≤3% mean and ≤5% worst absolute deviation of the inferred σ from the requested σ for both contestants.
3. For **no_loss**, require PSNR at least as high, p99 no higher and boundary RMSE no higher than the target, separately on every calibration and evaluation photo. Compare raw values, with zero tolerance. **with_peak** also requires maximum error no higher. A tie counts as a pass. Per-method checks are in [quality.csv](../../../results/cpu-precision/quality.csv). Positive margins mean better quality for the row's method. Minima and paired medians describe all photos, including misses.
4. **aggregate** uses the [previous two-sided limits](../rematch#quality-and-ranking). **within** additionally requires absolute differences of at most 0.5 dB in PSNR and 0.25 byte in both p99 and boundary RMSE on each photo. **unrestricted** considers time alone. Rankings use a single fixed configuration per strength. `cal_pick` uses calibration alone. `fastest` is the observed held-out median winner among configurations passing both splits. Identical fast and default settings count once. Rankings exclude no photos.
5. An additional untimed [full-frame replay](full.py) compares Precise and both ImageJ settings on **every RGB value** on all 300 evaluation photos. The independent [FP64 oracle](oracle.py) convolves rows and columns using real Fourier transforms, with at least 5σ of replicated padding on each end to prevent wraparound. On every frame it must agree with the direct reference at all sampled positions within 10⁻⁹ byte. Replayed sample metrics must exactly reproduce the timed session. The full-frame check computes all four scores anew, plus the number of output channels farther than half a byte from the reference. It provides an extra test for these three methods. Other rivals are ranked on the common sampled protocol.

[pairs.csv](../../../results/cpu-precision/pairs.csv) divides each rival's median trial time by Precise's time **on the same photo**, then takes the median across photos. A ratio above one favors Precise. The 95% percentile intervals use 4,000 paired photo bootstrap samples, seed 651079. These intervals describe the photo sample on one machine. They do not capture host-to-host variation. Summary CSVs round for display. Pass counts use the lossless CSV inputs.

## Verify and reproduce

From the repository root, the first three commands use the Python standard library. The fourth also needs NumPy and checks the archived library and benchmark source hashes.

```sh
p=benchmarks/cpu/photos/precision
python3 "$p/audit.py"
python3 "$p/chart.py"
python3 "$p/initial.py"
python3 "$p/audit.py" --bootstrap --check-sources
```

For a new run use a Linux x86-64 AVX2/FMA host with four physical cores, Clang 19, CMake, Ninja, OpenJDK 21, Rust 1.92, Python 3.13, curl and FFmpeg development libraries. See [pinned build dependencies](../contenders#replay-on-a-compatible-linux-x86-64-cpu) and [Blender license and extraction](../blender). Download the [DIV2K training HR archive](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) separately. External code is built outside the repository and stays separate from HyperBlur.

```sh
work=$(mktemp -d)
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python3 -m pip install -r benchmarks/cpu/photos/requirements.txt JPype1==1.8.1
python3 benchmarks/cpu/photos/precision/oracle.py
bash benchmarks/cpu/photos/precision/replay.sh /path/to/DIV2K_train_HR.zip "$work"
```

[replay.sh](replay.sh) builds the adapters, runs both passes and writes the summaries in `$work/results`. The strict environment and control checks can reject different software versions or pixel rounding. To exercise the native and portable implementations locally, pass [check.py](check.py) the paths to two shared libraries, first with SIMD enabled and then with `-DHYPERBLUR_SIMD=OFF`. This checks 108 in-place layouts and compares both builds to FP64 at the five measured strengths.

## Boundary comparison

[initial.py](initial.py) checks the two ImageJ settings and Precise from the first session against the final one. Every paired ImageJ score must agree, and only the CPU library binary may differ among the first session’s recorded hashes. That session retained 4,500 evaluation records for the three methods and used the common sampled reference. Only the final library underwent the additional all-pixel check.

To verify the first implementation’s hashes or rerun that version, use [initial.patch](initial.patch) in a fresh temporary copy of the current tree. Include the precision results folder in that copy. Run `git apply benchmarks/cpu/photos/precision/initial.patch` there, followed by `python3 benchmarks/cpu/photos/precision/initial.py --check-sources`. For fresh timings, build the adapters following [replay.sh](replay.sh) and invoke [run.sh](run.sh) with those binaries, the archive and a new output directory. Use separate copies for the two historical patches.

## Earlier library revision

For the dispatch and rematch source hashes, first reverse the precision changes **in a temporary copy**. The additional precision source is unused by the old CMake build. The older fitted studies need one further [source restoration](../dispatch#earlier-source-revision).

```sh
old=$(mktemp -d)
mkdir -p "$old/native" "$old/benchmarks/cpu" "$old/benchmarks/results"
cp -R native/cpu "$old/native/"
cp -R benchmarks/cpu/photos "$old/benchmarks/cpu/"
cp -R benchmarks/results/cpu-{native,amd,arm,photos,contenders,dispatch,rematch} "$old/benchmarks/results/"
(cd "$old" && git apply benchmarks/cpu/photos/precision/area.patch && \
  python3 benchmarks/cpu/photos/dispatch/analyze.py --check-sources && \
  python3 benchmarks/cpu/photos/rematch/results.py --check-sources)
```
