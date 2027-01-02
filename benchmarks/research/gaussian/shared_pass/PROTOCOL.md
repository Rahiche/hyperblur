# Reproduction and controls

[Findings](README.md) · [Raw results](results/) · [Verifier](verify.py) · [Parent protocol](../authors/PROTOCOL.md)

## Try it locally

Run from this directory in an Apple Silicon environment with Xcode, Python 3.14 and the [Python packages](../requirements.txt). The renderer needs neither original-library downloads nor a network connection. The input must be opaque and each dimension between 2 and 8192. The grid comparison currently requires σ64. For HyperBlur and full DCT choose 32, 48, 64, 80 or 96.

```bash
export PYTHON=python3 PYTHONDONTWRITEBYTECODE=1
base=$(mktemp -d)
bash prototype.sh "$base/work"
for method in hb grid110 same8; do
    "$PYTHON" render.py "$base/work" ../authors/rounding.png "$base/$method.png" --method "$method"
done
```

The clean build printed the same decoded RGBA digest for all three, matching the independent reference for w64-3, `17c2471641f2d407ee1bed8d6a0899feb53489be84316ea35651eddbe44b3aa4`. Select hbDot or gridDot110 for the direct comparison. The image is processed in its encoded byte space. There is no color management. This prototype leaves the app and production code untouched.

## Validate the record

```bash
shasum -a 256 -c source.sha256
shasum -a 256 -c results.sha256
python3 verify.py | diff - results/verification.txt
python3 report.py | diff - results/summary.txt
python3 chart.py | diff - results/paired.svg
```

For a full replay, the parent study's author and published scratch trees can be reused. If starting without them, [prepare.sh](prepare.sh) builds the minimum parent inputs. This downloads public photo data, Berkeley images, pinned sources, Halide and scratch CMake. The [dependencies](../authors/dependencies.sh) require the Homebrew 0.17.4 static libass build and supporting libraries listed in the parent protocol. Allow several GB. No images or third-party binaries are redistributed. Use absolute scratch paths and a fresh output directory.

```bash
export PYTHON=python3
base=$(mktemp -d)
bash prepare.sh "$base/authors"
bash replay.sh "$base/authors" "$base/authors/previous" "$base/study"
```

[Replay](replay.sh) stages scripts privately and prints its results directory. I ran these experiments in stages using the already prepared input trees. I separately rebuilt the opt-in renderer from scratch and ran [ASan and UBSan](results/sanitizer.txt) over both variants at odd and even sizes. I did not repeat the whole dependency download and combined replay from an empty machine. Platform timings will vary.

## Measurement and quality

One unpinned Apple M3 CPU thread, 8 GB, macOS 26.3, Apple Clang 17, native ARM64 NEON. No CPU/GPU overlap. One thread requested for BLAS, Accelerate, OpenMP and Halide. Native loops use Clang -O3 without fast math and with explicit FMAs. Each timed call includes construction, coefficient calculation, scratch allocation, conversion, boundary treatment, rendering, packing, any density fallback and teardown. Source and destination allocation, file I/O, SHA-256 and scoring are outside. The Python driver precomputes a radius table independently of frames. Halide is given its warmed JIT, buffers and coefficients. Its first cold visit was about 61 s, retained in the CSV. No blurred values are reused.

For each scene and method [match.py](match.py) records two warmups with negative indices, followed by four shuffled visits per launch in [paired.sh](paired.sh) and [final.sh](final.sh), three in [order8.sh](order8.sh). Each group and seed is a fresh process. Every visit hashes its entire output. The primary medians aggregate per-photo medians equally. Paired ratios divide the two per-photo medians before taking the median over photos. P95 and maximum pool timed visits. Exploration files have fewer or zero timed visits. The chart averages the two launch medians for each photo and method.

The [target](../quality.py) uses independent FP64 padded SciPy transforms. For the six earlier photos and ten earlier witnesses the actual reference files are vDSP renders checked by SHA against the previous independent scores. For six further photos, [validate.py](validate.py) also computes direct spatial sums on a 17 × 19 grid including boundaries. Maximum discrepancy was below 6e−13 code. [First new group](results/gallery.txt) · [Final group](results/extra.txt) · [Earlier sources](../published/gallery.txt). Crops are centered with no resizing. Six 1080p tests reuse the first new group's centers at σ32 and 96. The reference hashes are in [ref.csv](results/ref.csv) and [extra.csv](results/extra.csv). A matching image requires identical bytes. On near ties [tail.py](tail.py) additionally counts deviations above 0.500000001 code.

## What each program changes

* The [native experiment](live.py) captures pre-byte output in new wrappers around the [same upstream implementations](../authors/PROTOCOL.md). Three timed visits follow one warmup. SlidingConv uses FP32 with optimized coefficients, order nine, radius 320, 320 replicated halo, and the loop version of the author's schedule. Its raw repack reproduces the previous six output hashes. libass uses actual NEON dispatch, a 384-pixel replicated halo and a substituted stripe-pack callback. It passes Q14 samples scaled by 255/16384 to the screen. This removes the library's final dither. It differs intentionally from the normal output.
* [attach.h](attach.h) constructs the actual retained grids, risk information and precision steps of mode 55 for external predictors. It skips HyperBlur's dense knot synthesis. The unchanged screen tests distance to half with the original local thresholds and caps. For cap and lift only, the first admission uses the [per-photo oracle width](coverage.py) plus 1e−5, then signals admission to the duplicated test inside fix. Lift adds 3WH to the first budget. The other rules stay. These tests diagnose the predictor precision needed by the sparse procedure. They do not optimize a detector specific to the upstream implementation.
* The [FP64 DCT](dct.h) uses the shared window difference and two-FMA sliding recurrence from [Otsuka et al.](https://fukushima.web.nitech.ac.jp/paper/2020_vcip_otsuka.pdf) with two independent lines per register and an 8 × 8 transpose. Alpha is free because the inputs are opaque. Orders count nonconstant harmonics in addition to DC. The [radius selector](../published/compare_cpu.py) minimizes squared kernel error. The raw DCT was checked against independently reconstructed spatial taps across 25 combinations of size, order and σ. The worst absolute discrepancy was below 2e−10 code. [Validation](results/validation.csv)
* The [grid version](grid.h) filters the stride-16 lattice before synthesis. For σ64 each knot lands on a grid site. It uses FP64 recurrence states and FP32 storage between axes, with clamped grid guards. Grid0 repeats the parent path in the modified build. Grid11 uses the first 11 harmonics of its fitted taps. Grid110 uses 10 harmonics of the finite target divided by the sixfold box response. With θ = 2πk/55, the frequency sample is the normalized sum of g(j) cos(jθ/16), divided by [sin(θ/2)/(16 sin(θ/32))]⁶. DC is exact. Both variants keep the fitted sparse checks. [Order sweep](results/gridsearch.csv)
* [create.py](create.py), [ladder.py](ladder.py) and [transfer.py](transfer.py) generate scratch copies only. The original 55 / 57 switch changes the last calculation from strips to the full FP64 dot. The profile guard can only escalate additional points. It enters the same early test that previously asked for three transverse samples, with margin 0.0008/σ on ordinary tiles. A positive test also raises the final margin. The extra code is in [profile.h](profile.h). A final cap on sparse work always requests the full FFT.

## Reading the raw files

| Label or group | Meaning |
|---|---|
| main, fresh, extra | Earlier six photos, first three unseen photos, final three unseen photos |
| hard, small | Original ten witnesses and six 1080p crops |
| hb, hbDot | HyperBlur with strip or direct final query |
| rawK, sameK, plainK | Full-resolution DCT order K without repair, with the shared strip pass, with the direct version |
| tightK, fiveK | DCT admitting within 1e−5 or 5e−6 of half, respectively. Tight8 failed one fresh 4K byte and three historical witness bytes |
| grid110, gridDot110 | Reduced DCT with the same strip or direct check |
| base, safe, always | Original detector, eleven additional quantiles, unconditional escalation at the intermediate test |
| p12, z12 | Profile threshold 12. The latter also tightens the last unflagged margin to 0.5e−6 |
| d, s, D, S, A, F in sweeps | Direct or strip, upper case for added quantiles, A and F force the intermediate alert with strip or direct. A numeric suffix is the ordinary final margin in billionths of a code. −1 leaves it unchanged, −2 skips the last check everywhere |
| end, retest | Shared profile guard comparison, then independent order-8 challenge after a Berkeley error with order 7 |
| first, second, third, full, enhanced | Counts of the first three checks, full dots, and elevated risk decisions. Negative enhanced signals a rerender |
| three, periodic, comb, holes, slant | Holes at original probes, periodic gaps, finer periodic gaps, holes at both probe sets, random eight-pixel fragments. Slant is an internal filename for fragmented straight strokes |

The [targeted generator](gaps.py) changes a compact central patch to bring one channel near half at a specified site. It uses direct Gaussian coefficients and no fitted weights. The first two final sets reuse development examples. The last three seeds contain 750 further examples from related families. [Audit](audit.py) checks whole images for every original probe failure plus Berkeley and earlier HD cases. [verify.py](verify.py) checks reference hashes, identity of pairs across launches, gate counts, probe membership and full-audit coverage. These finite checks do not prove correct rounding.
