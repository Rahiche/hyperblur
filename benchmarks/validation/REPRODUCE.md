> Historical audit of the original implementation. Use [the current benchmark](../../RESULTS.md) and [current protocol](../../doc/BENCHMARKS.md) for the revised package. Source references below use the archived revision.

# Reproducing the 0.2 baseline

Run commands from the project root in a macOS shell. They stage the source in a fresh temporary directory. Keep the same shell open so the directory variables and functions persist. The review used an Apple M3 on macOS 26.3, the Metal 3.2 compiler mode available here, Flutter 3.47.5 and Dart 3.13.4. The baseline labels its environment Metal 4. The replay establishes behavior in the local environment only.

## Setup and arithmetic

```sh
review_dir="$PWD/benchmarks/validation"
work_dir="$(mktemp -d /private/tmp/hyperblur-review.XXXXXX)"
project_dir="$work_dir/snapshot"
mkdir "$project_dir"
git archive e6255619ad9223e720b7356070129715821a7b85 | tar -x -C "$project_dir"
cd "$project_dir"
printf '%s\n' "$work_dir"
python3 "$review_dir/check_math.py"
```

[check_math.py](check_math.py) uses the Python standard library. Its transfer-function examples compare the ideal continuous formula to a normalized finite residual and one reconstruction phase. Its timing ratios are arithmetic on the recorded data.

## Flutter

I used a temporary copy without previous dependency metadata. The offline commands use the installed package cache. On a machine with an empty cache omit `--offline` when resolving dependencies.

```sh
mkdir -p "$work_dir/flutter/apps"
cp -R lib shaders test example pubspec.yaml analysis_options.yaml "$work_dir/flutter/"
cp -R apps/flutter_demo "$work_dir/flutter/apps/"
cd "$work_dir/flutter"
flutter --version
flutter pub get --offline
flutter analyze --no-pub
```

For the clean-checkout check, start without `.dart_tool` and build artifacts in the copy. The first analysis exposed the unresolved nested demo. Continue with its separate dependencies.

```sh
flutter test --no-pub -r expanded
(cd apps/flutter_demo && flutter pub get --offline && flutter test --no-pub -r expanded)
flutter analyze --no-pub
cp "$review_dir/audit_probe_test.dart.txt" test/audit_probe_test.dart
flutter test --no-pub -r expanded test/audit_probe_test.dart
cd "$project_dir"
```

Compare the printed values to [probes.txt](probes.txt). The test file is stored as text to keep it outside normal Flutter discovery. The probes print the fields, colors and captured exception, so read the output even if the runner reports success. They exercise the test renderer. Real backend and on-device profile results remain separate experiments.

## Original Metal suites

Use the Xcode command-line tools with a Metal compiler and an accessible Metal device. The harness paths are relative to the binary's working directory.

```sh
mkdir -p "$work_dir/metal" "$work_dir/flutter_demo/assets"
cp benchmarks/metal/*.mm benchmarks/metal/*.metal "$work_dir/metal/"
cp -R apps/flutter_demo/assets/images "$work_dir/flutter_demo/assets/"
build_review_library() {
  xcrun -sdk macosx metal -std=metal3.2 -c "$1.metal" -o "$1.air" &&
    xcrun -sdk macosx metallib "$1.air" -o "$1.metallib"
}
build_review_host() {
  clang++ -O3 -std=c++17 -fobjc-arc -framework Foundation -framework Metal \
    -framework MetalPerformanceShaders -framework CoreGraphics \
    -framework ImageIO -framework AppKit "$1.mm" -o "$1"
}
cd "$work_dir/metal"
build_review_library shaders
build_review_library eval_shaders
build_review_host verify_final && ./verify_final > verify.txt
build_review_host bench && ./bench > other.txt
build_review_host eval_suite && ./eval_suite > eval.txt
build_review_host uv_temporal_ablation && ./uv_temporal_ablation > uv.txt
cd "$project_dir"
```

Saved outputs are [verify.txt](verify.txt), [other.txt](other.txt), [eval.txt](eval.txt) and [uv.txt](uv.txt). The UV harness compiles its additional source at runtime. The words “verified”, “same”, “exact” and “ground truth” in raw output come from the original source. Timings vary with load and clock state.

## Matched output size and stripe test

[compare.py](compare.py) generates separate sources based on the snapshot of [verify_final.mm](https://github.com/Rahiche/hyperblur/blob/e6255619ad9223e720b7356070129715821a7b85/benchmarks/metal/verify_final.mm) and [shaders.metal](https://github.com/Rahiche/hyperblur/blob/e6255619ad9223e720b7356070129715821a7b85/benchmarks/metal/shaders.metal). It expects a new output directory and checks the source edits. Differences are inspectable with `diff -u`. The generated reconstruction is specific to S=32. Do not reuse the constant for other scales.

```sh
python3 "$review_dir/compare.py" "$work_dir/control"
cd "$work_dir/control"
build_review_library shaders
build_review_host verify_final
./verify_final > trial-1.txt
./verify_final > trial-2.txt
./verify_final > trial-3.txt
cd "$project_dir"
python3 "$review_dir/compare.py" "$work_dir/stripes" --stripes
cd "$work_dir/stripes"
build_review_library shaders
build_review_host verify_final
./verify_final > stripes.csv
cp "$review_dir/plot_stripes.py" .
python3 plot_stripes.py
cd "$project_dir"
```

- The control uses σ=64 and the original synthetic scene. It rounds dimensions upward, registers the last tile physically, uses the common RGBA8 input for FP32 reference filtering, removes the metric crop, times a native blit, scores the box-chain output and adds its prepass-only variant. The original shader arithmetic of the reduction and residual stages is unchanged. The full-size score includes 8-bit output quantization.
- Each GPU timing is the upper middle sorted command-buffer duration, using the harness's 20–30 warmups and 120–150 iterations per method. The report uses the median of each column across [trial 1](trial-1.txt), [trial 2](trial-2.txt) and [trial 3](trial-3.txt). Full-image speedup is the MPS median divided by the method's full-image median. Quality comparisons use the same reference and all RGB pixels. The comparison does not impose equal image error.
- The stripe run disables repeated timing and changes only the scene and reporting around the same full-output kernels. One column in each period of 32 is white. The position is swept across all 32 offsets. [stripes.csv](stripes.csv) reports the red-channel mean and extrema in the interior, excluding 256 pixels on all sides. [plot_stripes.py](plot_stripes.py) checks the reference and dense controls and generates [the chart](stripes.svg).
