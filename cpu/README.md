# HyperBlur CPU

The [C++17 library](../native/cpu/README.md) accepts four-channel byte images through a [C API](../native/cpu/include/hyperblur.h). Start with [the C example](../native/cpu/examples/example.c). The CPU library runs independently of Flutter and Metal.

## Choose a mode

| Goal | Start with | Compare |
|---|---|---|
| Fast processing of decoded images | Default SIMD or portable backend | [Intel, AMD and Arm](../benchmarks/results/cpu-dispatch/README.md) · [Matched OpenCV tests](../benchmarks/results/cpu-rematch/README.md) |
| Strict agreement with a Gaussian reference | Precise | [300 photos at five strengths](../benchmarks/results/cpu-precision/README.md) · [Every-pixel audit](../metal/HyperBlur%20Findings/CPU/README.md) |
| JPEG in and JPEG out | Measure the whole pipeline, including conversion | [4K reduced decoding](jpeg/experiment/README.md) · [Larger photo study](photos/README.md) |

The strict ImageJ comparison applies to Precise. The default mode prioritizes throughput. On one Intel host, Precise ran 5.40–7.26× as fast as standard ImageJ under the four per-image checks. In a different study, JPEG decoding and encoding limited the gain over the earlier fitted implementation to 1.04–1.38×.

## Build and verify

Run `make test-cpu` from the repository root with CMake 3.16 or later. It tests the C example and C++ tests with SIMD enabled and disabled. The canonical source is `native/cpu`. The shortcuts `library`, `benchmarks` and `gaussian` open the library, benchmark harness and additional research respectively.

- [M3 experiments](m3/README.md) include the original [comparison](m3/comparison.csv), [tuning](m3/tuned.csv) and [JPEG measurements](m3/jpeg.csv).
- [Photo protocol](photos/METHODS.md), [reproduction guide](photos/REPRODUCE.md) and [results viewer](photos/results/results.html) preserve the early study. Later comparisons live in [benchmarks/results](../benchmarks/results).
- [Motion player](trials/motion/player/index.html) uses precomputed frames. [4K trials](../benchmarks/research/gaussian/motion4k/README.md), [matched substitutions](../benchmarks/research/gaussian/cpu_controls/README.md) and [correction controls](../benchmarks/research/gaussian/shared_pass/README.md) explain why the timing results depend on the comparison.
- [Exploratory runs](trials) include rejected trials and partial frame sets. The study reports identify the accepted runs. [Original buffers](trials/intermediates.csv) map 747 filenames to 418 unique compressed streams. Run `make pixels` to check them. To reconstruct all the files in a **new** directory with at least 12 GB free, run `python3 tools/evidence.py pixels --output build/original-pixels` from the root.
