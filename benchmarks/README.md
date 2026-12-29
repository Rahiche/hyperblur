# Experiment index

Start with the [measurement protocol](../doc/BENCHMARKS.md). [The analysis](../RESULTS.md) uses the [measured results](results/comparisons), [layout and reconstruction study](results/phase), [CPU study](cpu/README.md), [live particle runs](live/README.md) and the numerical models.

| Question from the [0.2 review](validation/CHECKS.md) | Current evidence or change |
|---|---|
| Does the speed comparison include the same output? | [Metal](metal/verify_final.mm) and [CUDA](cuda/coverage_bench.cu) interleave field and full-frame trials. Quality comes from the full pass. Copy timings are controls. |
| What happened to thin lines? | [Native phase sweep](results/comparisons/metal_stripes.csv) and [Flutter pixel tests](../test/quality_test.dart) cover translation, including an explicit sparse failure in the native sweep. |
| What does the package actually run? | [Capture, history, DPR, memory and fallback semantics](../doc/USAGE.md) and an [interactive example](../example/lib/main.dart). |
| Does the method have an analytic guarantee? | [Integer moment verification](validate.py), [frequency model](frequency.py), and [counterexample](../RESULTS.md#53-translation-aliasing-and-a-counterexample). The guarantee is restricted to the stated signal classes. |
| Which changes improve image quality? | Equal-count controls isolate the sampler and residual. The border test isolates edge handling. |
| Do real panels benefit? | [Profile application](../example/lib/benchmark.dart) measures separate and batched cards against three Flutter alternatives, with a distinct overlap case. |
| Which mobile and demo claims survive? | GPU and app stage measurements are separated. No display or power claim is retained. [Older videos](../docs/benchmarks.html#archive) contain historical overlays. The two mobile labs have build checks only for this revision. |
| Can the results be repeated? | The protocol includes commands, warmups, precision, references and aggregation. Raw samples and numerical checks ship in this repository. |

The other Metal programs, the CUDA legacy main, and the Android, iOS and macOS labs are supplementary experiments. Historical filenames can contain old method names. Their ZC rows normally stop at the coarse field, and their reference images, crops and tuning differ. The summaries directly in `results/` predate the current code. Use [the archived audit instructions](validation/REPRODUCE.md) to reproduce the original experiments.

Current limitations include unmeasured physical phone pacing and power, independent replication, broader natural video and HDR testing, directly running upstream implementations and calibrated user judgments. Reduced-resolution capture can lose fine content. No sparse coverage rule here can guarantee arbitrary input accuracy.
