## What was measured

The final run used one Google Compute Engine n2-standard-8 with an Intel Xeon Cascade Lake at 2.80 GHz, Debian 13 and Clang 19.1.7. The Release C API selected AVX2 and FMA. Each blur used one CPU thread. Four workers processed independent photos on separate physical cores. The inputs were the same 1344 × 864 opaque decoded pixels from the [DIV2K manifest](../../../benchmarks/results/cpu-photos/manifest.csv). The first 30 images were reserved for calibration. Only the following 300 count in the headline results. The corpus has appeared in earlier studies, so independent replication on new photos would be valuable.

Every earlier competitor returned for this session. The set included ImageJ 1.54p on OpenJDK 21, OpenCV 5.1 with IPP, the pinned Blender 5.4 Fast Gaussian CPU code in a serial adapter, 27 specialized AVX2 grid settings, CImg 3.5.5, FFmpeg 7.1.6 and four libblur 0.24.5 modes. See the [adapters and timing boundaries](../../../benchmarks/cpu/photos/contenders#implementations-and-timing-boundaries). The reported times exclude image codecs, plan creation, application startup and quality checks. ImageJ's color conversions and the Blender adapter's conversions are timed. Some competitors get prearranged input planes or free in-place restoration.

The common ranking uses the same sampled FP64 Gaussian as earlier studies, with higher precision retained in the reported scores. Every image is included. The separate all-pixel pass checks Precise and both ImageJ settings. The direct and spectral references use the same discrete five-sigma truncation, replicated edges and byte-value color space.

## Evidence

- [Reproduction and checks](../../../benchmarks/cpu/photos/precision) · [Source hashes](../../../benchmarks/results/cpu-precision/sources.sha256) · [Run settings and binary hashes](../../../benchmarks/results/cpu-precision/settings.json) · [Frozen methods](../../../benchmarks/results/cpu-precision/selection.json)
- [All method summaries](../../../benchmarks/results/cpu-precision/summary.csv) · [Paired ratios and confidence intervals](../../../benchmarks/results/cpu-precision/pairs.csv) · [Zero-loss counts and margins](../../../benchmarks/results/cpu-precision/quality.csv) · [Rankings and calibration picks](../../../benchmarks/results/cpu-precision/rankings.csv)
- [All-pixel scores](../../../benchmarks/results/cpu-precision/full-summary.csv) · [All-pixel comparisons](../../../benchmarks/results/cpu-precision/full-quality.csv) · [All-pixel raw data](../../../benchmarks/results/cpu-precision/full.csv.gz)
- [Calibration](../../../benchmarks/results/cpu-precision/cal.csv.gz) · [Evaluation](../../../benchmarks/results/cpu-precision/test.csv.gz) · [Single-worker control](../../../benchmarks/results/cpu-precision/solo.csv.gz) · [Step widths](../../../benchmarks/results/cpu-precision/edges.csv.gz) · [Blender probes](../../../benchmarks/results/cpu-precision/probes.json.gz)

These measurements support a result for specific CPU implementations, input types and blur strengths. They do not establish a world speed record, exact Gaussian output, or performance on GPUs, JPEG pipelines, HDR, transparent images or other architectures.
