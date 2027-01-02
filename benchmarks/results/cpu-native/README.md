# Native CPU library measurements

**Historical run.** HyperBlur here used the fitted reconstruction. See the [AVX2 and NEON rerun](../cpu-dispatch) for the current default and the [earlier source revision](../../cpu/photos/dispatch#earlier-source-revision) for exact replay.

[Results and interpretation](../../cpu/photos) · [Public C API](../../../native/cpu/include/hyperblur.h) · [Experiment driver](../../cpu/photos/study.py) · [Analysis](../../cpu/photos/report.py)

These measurements use the Release shared library through `hyperblur_plan_create`, `hyperblur_apply` and `hyperblur_plan_destroy`. The [prototype data](../cpu-photos) are a separate study. No timing in this folder is from the prototype.

## Evidence

| File | Contents |
|---|---|
| [summary.csv](summary.csv) | Per-stage and per-method elapsed time, timing percentiles, image errors, effective widths and stage costs |
| [pairs.csv](pairs.csv) | Paired ratios, confidence limits, wins, losses, quality checks and sensitivity by method, strength and stage |
| [test.csv.gz](test.csv.gz) | 300 held-out photos × 53 method / mode / sigma combinations, three trials per record |
| [cal.csv.gz](cal.csv.gz) | 30 calibration photos measured afresh at the same settings, two trials per record |
| [solo.csv.gz](solo.csv.gz) | One-worker control on 15 of the held-out photos at σ16 and σ64, three trials |
| [edges.csv.gz](edges.csv.gz) | Horizontal and vertical effective sigma estimates at eight edge positions per configuration |
| [settings.json](settings.json) | Runtime versions, single-threaded CPU settings, worker affinity, binary and corpus hashes, frozen choices |
| [sources.sha256](sources.sha256) | Exact measured native and driver source hashes and original input manifest hash |
| [validated.json](validated.json) | Fresh pixel checks against the official Blender 5.4 alpha on two image sizes and all five sigmas |

## Machine and build

Google Compute Engine in us-central1-a, N2 standard with 8 vCPUs, four guest cores and 32 GiB RAM. Intel Cascade Lake Xeon at 2.80 GHz, Debian 13, Clang 19.1.7, Linux x86-64. The library was built via [build-study.sh](../../cpu/photos/build-study.sh) with CMake, Ninja, Release, shared linking, SIMD enabled, `-O3 -DNDEBUG -march=native` and the library's `-ffp-contract=off`. Its native and C example tests passed before the run. The Blender CPU shim uses its own compile flags. See the [Blender notes](../../cpu/photos/blender) for the pin, license and validation procedure. Only the isolated CPU loops were timed.

## Reading the records

- `i` joins the [original input manifest](../cpu-photos/manifest.csv). All source PNGs and generated Q95 byte streams must match their recorded SHA-256 digests before timing. IDs 0–29 are calibration indices and 30–329 are evaluation indices. The solo control reuses 30, 50, …, 310. No additional crops count as independent images.
- `u8` uses decoded full-size BGRA8 with opaque alpha. `jpeg` is full Q95 decode, conversion, processing and full-size Q90 encode. Quality is measured after JPEG re-decoding. The reduced-decode prototype experiments are excluded.
- `hb` is the public native library. `qT` is OpenCV with working step T, float Gaussian and padded float enlargement. `mT` uses repeated 2× byte area reductions, byte Gaussian and byte enlargement. `rT` uses direct BGR JPEG decode, area reduction and byte filtering without alpha conversion. `blender` uses OpenCV input conversion as in the previous study. `blender-native` uses a compiled input conversion on the same pixels. Both include output conversion.
- `t0`, `t1` and, if present, `t2` are elapsed milliseconds. `ms` is the within-image median. `decode` includes required alpha expansion. `filter` includes any conversions to and from float. `core` excludes those conversions for Blender. `encode` covers in-memory JPEG output. Stage medians need not add to the total. Full-size output arrays and library plans are reused. Internal temporary allocations and Python dispatch count.
- The reference uses a normalized, direct, separable double-precision Gaussian truncated at ±5σ with source clamping. The output sample grid uses every seventh pixel with varying offsets and includes the outer rows and columns. `psnr` is computed over the sampled RGB values. `p99` and `max` are absolute channel errors, and `edge_rmse` covers the outer lines. The target remains unrounded in byte units.
- `setting=frozen` identifies the previously calibrated OpenCV candidate. `fine-grid` is an extra OpenCV control on HyperBlur's step where it differs. `fast` is the lower-precision alternative. These labels describe the settings. Use `both` for the actual quality verdict.
- `speed` is the median of per-photo rival time divided by HyperBlur time. Values above one favor HyperBlur. `faster`, `slower` and `ties` count HyperBlur's outcomes. `ci_low` and `ci_high` are the 2.5th and 97.5th percentiles of 4,000 paired photo bootstrap medians using seed 651079. They describe this sample on this machine. They exclude between-machine variation and are unadjusted for multiple comparisons.
- `db` is the median paired PSNR difference, HyperBlur minus rival. `worse_05` and `better_05` are counts beyond −0.5 and +0.5 dB. `n_within_05` and `n_within_025` count absolute differences at most 0.5 and 0.25 dB. `n_three_limits` requires the 0.5 dB limit and simultaneous gaps of at most 0.25 on both error metrics. `subset_speed` is only descriptive and only listed with at least 30 such photos. The primary speed includes all photos.
- `both=1` requires a pass on both calibration and the indicated split. The maximum mean and worst absolute relative width errors are 3% and 5%. The absolute median paired PSNR gap must be ≤0.5 dB, the 90th percentile absolute PSNR gap ≤1.5 dB, and median absolute differences in p99 and edge RMSE each ≤0.25 byte value. Equal scores against this target do not establish perceptual equivalence.

## Verification

Run from the repository root. The first command needs only the Python standard library. The second additionally checks the bootstrap intervals, measured revision and rounded prototype errors. The source check is specific to the exact tested revision.

```sh
python3 benchmarks/cpu/photos/report.py
python3 benchmarks/cpu/photos/report.py --bootstrap --check-sources --audit-prototype
```

The optional prototype audit compares rounded quality measurements, without inferring pixel identity. The native tests use separate pinned full-frame hashes to check implementation parity. See the [replay instructions](../../cpu/photos#replay-the-native-study) to rerun the workload on a new machine.
