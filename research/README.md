# HyperBlur Research

The fastest implementation depends on how much of the source changes, the precision needed and how often a cached image can be reused. These experiments compare those costs using the same inputs and output sizes within each test.

[Results by workload](overview.md) · [Detailed measurements](../RESULTS.md) · [Benchmark methods](../doc/BENCHMARKS.md)

[Try the stored-level comparison offline](levels/Stored%20Levels.html) · [See the 12-bit and 13-bit outputs](precision/results/bits.png) · [Explore the image differences](precision/results/diff.png)

## Performance, quality and memory

| Question | Experiment | Data and checks |
|---|---|---|
| Does less storage make a frame faster? | [Four versus six fields](levels/field-checks/README.md) | [iPad timings](levels/Level%20Lab%20120%20-%20iPad/Research/Findings.md) · [Frame presentation](levels/Level%20Lab%20120/README.md) · [Precision bounds](levels/Level%20Lab%20120%20-%20iPad/Research/Proof.md) |
| How does rounding affect the number of cached levels? | [Interpolation and CPU controls](precision/README.md) | [Measured error](precision/results) · [Rounding tests](precision/continuous) · [Level Lab](levels/Level%20Lab/README.md) |
| Which step saves CPU time? | [Matched filters on Apple M3](../benchmarks/research/gaussian/cpu_controls/README.md) | [Independent implementation](../benchmarks/research/gaussian/cpu_controls/direct.cpp) · [Correction costs](../benchmarks/research/gaussian/shared_pass/README.md) |
| Does the result hold as the image moves? | [4K motion tests](../benchmarks/research/gaussian/motion4k/README.md) | [Measurement protocol](../benchmarks/research/gaussian/METHODS.md) · [Animation viewer](../metal/motion-viewer/index.html) |
| How can panels and transitions share work? | [Layer reconstruction](../benchmarks/weave/RECONSTRUCTION.md) | [Blend controls](../benchmarks/research/shared_blend/README.md) · [Independent layers](../benchmarks/fold/layers/RESULTS.md) |

## Verify the results

Run from the repository root with Python 3.10+ and Bash.

- `make check` compares each file in [the SHA-256 inventory](results.sha256) with its recorded hash.
- `make replay` recomputes CPU, Metal, Flutter and Fold comparisons, checks the interpolation bounds and audits the iPad measurements. This reuses existing readings. Measuring a new device requires running the corresponding benchmark.
- `make pixels` decodes and verifies the 747 CPU outputs recorded in [the buffer inventory](../cpu/trials/intermediates.csv). See the [CPU guide](../cpu/README.md) for restoring individual files to disk.

The [earlier trials](early-runs), [pilot measurements](pilots) and [control calculations](filter-checks) include exploratory runs. Use the workload-specific protocols to distinguish accepted runs from diagnostics. Report the device, resolution, blur setting, error metric and timing boundary when comparing implementations.
