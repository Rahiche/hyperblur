# AMD EPYC 7B13 photo benchmark

**Historical run.** HyperBlur here used the fitted reconstruction. See the [AVX2 and NEON rerun](../cpu-dispatch) for the current default and the [earlier source revision](../../cpu/photos/dispatch#earlier-source-revision) for exact replay.

[Three CPU comparison](../../cpu/photos#three-cpu-comparison) · [Timings and fidelity](summary.csv) · [Paired ratios and intervals](pairs.csv) · [Record definitions](../cpu-native#reading-the-records)

Google Compute Engine, us-central1-a, N2D standard with 8 vCPUs, 32 GiB RAM and four guest cores with SMT. AMD Milan, Linux x86-64, Debian 13, Clang 19.1.7. The Release library and C example passed CTest before measurement. The pinned OpenCV wheel reported IPP enabled. Four independent processes ran on cores 0–3, with one thread per filter.

The [input manifest](../cpu-photos/manifest.csv), [library and driver hashes](sources.sha256), [software settings](settings.json) and [method](../../cpu/photos#measurement-protocol) match the Intel workload. Retained records cover [30 calibration images](cal.csv.gz), [300 held-out images](test.csv.gz), [15 single-worker repeats](solo.csv.gz) and [step responses](edges.csv.gz). Each evaluation image has 53 configurations with three elapsed times each. Every reported ratio uses same-machine paired measurements.

The [ten full-frame validations](validated.json) compare the compiled CPU adapter with the official x64 Blender 5.4 alpha. The largest absolute RGBA discrepancy was below 4.18e-7. [Probe hashes and sampled values](probes.json.gz) allow an additional [Arm cross-check](../cpu-arm). All validation work was untimed.

From the repository root, run the following commands. The second needs NumPy.

```sh
python3 benchmarks/cpu/photos/report.py --data benchmarks/results/cpu-amd
python3 benchmarks/cpu/photos/architectures.py --bootstrap --check-sources
```
