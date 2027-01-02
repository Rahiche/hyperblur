## Three CPU comparison

**At σ32–96 the Release library beat the frozen high-quality OpenCV pipeline on all three tested CPUs.** Its lead was strongest on decoded pixels at σ64. JPEG decoding and encoding narrowed it. OpenCV won at σ16 with full JPEG input and output on every host, and with decoded pixels on AMD.

![Paired OpenCV time divided by HyperBlur time for five sigmas on Intel Xeon, AMD EPYC and Arm Ampere Altra](../../../benchmarks/results/cpu-dispatch/comparison.svg)

The table and plot show **OpenCV time divided by HyperBlur time**. Above 1× favors HyperBlur. Each value is the median of 300 within-host photo ratios. Every displayed comparison passed the [aggregate quality rules](#measurement-protocol) on both the calibration and evaluation sets. Each image was processed by one CPU thread.

TABLE1

### Timings at σ64

Median milliseconds per image. The last columns give the paired HyperBlur speed ratios and 95% intervals across photos. Blender includes conversion to and from float using the compiled input adapter. It represents isolated Fast Gaussian CPU loops in a serial host adapter. It excludes application and graph overhead.

TABLE2

QUALITY

### What changed between machines?

- The original N2 Intel Cascade Lake run is preserved. The new N2D AMD EPYC 7B13 and T2A Arm Ampere Altra runs used the same release source, compiler version, pinned dependencies, 30 calibration and 300 independent evaluation photos, five sigmas, randomization, thread counts and controls. All three VMs ran in the same Google Cloud zone. Four independent single-threaded requests ran on distinct cores. Each session also has 15 one-worker repeats.
- The source PNGs and Q95 input bytes matched the [manifest](../../../benchmarks/results/cpu-photos/manifest.csv). One enlarged **calibration** photo required [using the identical x86-generated JPEG on Arm](../../../benchmarks/results/cpu-arm#reproducing-the-one-enlarged-input). All 300 evaluation inputs regenerated directly on both new hosts. JPEG tests use full decode, actual output conversion and full-size Q90 encoding. These runs do not use decoder downscaling.
- HyperBlur uses SSE2 pixel kernels on x86 and NEON on Arm. The OpenCV builds differ in acceleration, including IPP on x86. The Blender adapter was compiled separately for each CPU. BLENDER
- These are within-host comparisons of specific builds. Memory, compiler code generation and VM scheduling can all affect the results. Bootstrap intervals describe the sample of photos on one VM per host type. They cannot measure CPU-family variation, GPU behavior or the cost of a complete Blender compositor.

### Is the library the fastest?

**A separate [Intel comparison with ImageJ, Rust libblur, FFmpeg, CImg and an AVX2 control](../../../benchmarks/results/cpu-contenders) found a faster implementation.** At σ64 the specialized AVX2 area-reduction and bilinear path took 1.20 ms at 58.77 dB, versus the library's 1.95 ms at 58.80 dB in that same session. It won on all 300 photos, with every pair within 0.25 dB and the edge and p99 limits. Its code is restricted to the benchmark dimensions on AVX2/FMA hardware. Its advantage has not been measured on Arm or JPEG pipelines. These findings limit the claim to the particular OpenCV and Blender comparisons above.

