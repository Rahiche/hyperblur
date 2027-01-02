# HyperBlur CPU dispatch study

[Results](../../../results/cpu-dispatch) · [Native library](../../../../native/cpu) · [Earlier three-machine run](../#three-cpu-comparison) · [Specialized AVX2 experiment](../contenders)

## What changed

This experiment times the shipping C API. The default, fast and fitted plans all use the same build and operate on identical input buffers. Plan creation is outside the clock. All three run in every randomized block. The default is constructed with `hyperblur_plan_create`, the other two with `hyperblur_plan_create_ex`. Existing callers receive the new default. Use `HYPERBLUR_FITTED` for the former reconstruction and rounding.

- **Default**, named `hb` in raw files, uses area reduction spacing and bilinear knot spacing of 4, 8, 8, 16 and 16 at σ16, 32, 48, 64 and 96. It retains the input cell sizes from the fitted version.
- **Fast**, named `throughput`, uses the fastest previously calibrated grids that passed the aggregate quality criteria in the [Intel contender study](../../../results/cpu-contenders). At σ48, both spacings increase to 16. At σ96, only the reconstruction spacing increases to 32. The other three settings deliberately duplicate default as independent timing controls. A difference between those duplicate timings measures noise.
- **Fitted** is the previous spline and corrected-ramp implementation, including the original x86 SSE2 and AArch64 tile and ramp paths. Earlier measurements are used to check its output, never as the timing denominator.
- The reduced-image OpenCV configurations are frozen. `qT` uses padded float enlargement, while `mT` and `rT` are lower-precision controls. `blender-native` is the [pinned Blender 5.4 CPU algorithm](../blender) with compiled input conversion and rounded byte output. Only this faster conversion path is retained here. The check compares sampled values with the earlier executable-validated AMD adapter. It does not run the Blender application for timing.

## Measurements

[bench.py](bench.py) extends the original [Linux runner](../study.py) with the new list of plans. It reuses the entire [photo protocol](../#measurement-protocol), including checksums, step phases, paired warm trials, single-threaded workers, FP64 convolution and the calibration/evaluation split. All methods materialize 1344 × 864 outputs. The `u8` workload filters opaque BGRA8. The `jpeg` workload includes full JPEG decode, conversion, filtering and full-size Q90 in-memory encoding. Its reference errors use the re-decoded result. No reduced JPEG decode is involved.

The 30 calibration photos verify settings fixed before this run. No current timing was used to choose a configuration. The same 300 held-out photos were evaluated at five strengths in both workloads, with three timed trials each. A 15-image subset at σ16 and σ64 was repeated with one worker. Tests use the same input manifest and seed as before. These measurements cannot establish results on different content, sizes, builds or thread counts.

The [report](analyze.py) uses the same [analysis code](../report.py) and limits as the earlier study. Every headline match needs the step-width control plus a pass on both calibration and evaluation. It requires mean absolute relative width error at most 3%, worst at most 5%, absolute median paired PSNR difference at most 0.5 dB, 90th percentile absolute PSNR difference at most 1.5 dB, and median absolute gaps in p99 channel error and outer-edge RMSE each at most 0.25 byte. The per-photo count separately requires the absolute 0.5 dB gap and both 0.25 error limits on that photo. No perceptual equivalence is implied.

## Reproduce the analysis

From the repository root, the first two commands require only Python's standard library. For the last command or a historical replay, [restore the measured revision](../precision#earlier-library-revision) in a temporary copy first. It checks source hashes and recomputes the intervals with NumPy.

```sh
python3 benchmarks/cpu/photos/dispatch/analyze.py
python3 benchmarks/cpu/photos/plot.py --dispatch
python3 benchmarks/cpu/photos/dispatch/analyze.py --bootstrap --check-sources
```

## Run the experiment

Use Linux x86-64 with AVX2 and FMA, or AArch64 NEON, with at least four physical cores available. This runner requires the accelerated backend and checks the runtime identifier for every plan. Use Python 3.13 on Linux with its fork start method, Clang 19, Ninja and CMake. The [build script](../build-study.sh) compiles the Release shared library with host-specific flags and downloads the SHA-verified Blender source separately. Download the public [DIV2K archive](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) outside the repository.

```sh
d=benchmarks/cpu/photos
host=amd  # intel, amd or arm
work=$(mktemp -d)
out="$work/$host"
python3 -m venv "$work/env"
. "$work/env/bin/activate"
python -m pip install -r "$d/requirements.txt"
bash "$d/build-study.sh" "$work/build"
python -u "$d/dispatch/bench.py" --build "$work/build" \
  --archive /path/to/DIV2K_train_HR.zip --out "$out"
python "$d/blender/probes.py" "$work/build/blender/blender.so" "$out/probes.json"
awk '{ print $2 }' "benchmarks/results/cpu-dispatch/$host/sources.sha256" | \
  xargs sha256sum > "$out/sources.sha256"
python "$d/dispatch/analyze.py" --root "$work" --host "$host" --write --check-sources
```

For Arm add `--jpeg "$work/0437.jpg"` to the bench command. Export that one enlarged calibration input on x86 as described in [the Arm notes](../../../results/cpu-arm#reproducing-the-one-enlarged-input). Its original hash is mandatory. All 300 evaluation JPEGs regenerated independently on each architecture.

The following untimed control checks normal CPU dispatch builds against the portable build. It covers odd and tiny layouts, padded and misaligned in-place inputs, both area modes and non-integer sigmas. The diagnostic frame check in the full run independently compares both plans with [direct FP64 reconstruction](../contenders/check_area.py) on every channel at both modes and every measured strength.

```sh
for simd in ON OFF; do
  cmake -S native/cpu -B "$work/$simd" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER=clang \
    -DHYPERBLUR_SIMD="$simd" -DBUILD_SHARED_LIBS=ON
  cmake --build "$work/$simd"
  ctest --test-dir "$work/$simd" --output-on-failure
done
python "$d/dispatch/parity.py" "$work/ON/libhyperblur.so" "$work/OFF/libhyperblur.so"
```

## Earlier source revision

The prior Intel, AMD, Arm and contender tables still use the original fitted implementation. Their standard verification commands work in the current tree. For the original source-hash checks or exact historical replay, apply both patches below in a **temporary copy**. The [source delta](fitted.patch) was verified against the archived hashes. The extra area files are ignored by the earlier CMake configuration.

```sh
old=$(mktemp -d)
mkdir -p "$old/native" "$old/benchmarks/cpu" "$old/benchmarks/results"
cp -R native/cpu "$old/native/"
cp -R benchmarks/cpu/photos "$old/benchmarks/cpu/"
cp -R benchmarks/results/cpu-{native,amd,arm,photos,contenders} "$old/benchmarks/results/"
(cd "$old" && git apply benchmarks/cpu/photos/precision/area.patch && git apply benchmarks/cpu/photos/dispatch/fitted.patch && \
  python3 benchmarks/cpu/photos/architectures.py --check-sources && \
  python3 benchmarks/cpu/photos/contenders/analyze.py --check-sources)
```
