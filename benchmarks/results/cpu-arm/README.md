# Arm Ampere Altra photo benchmark

**Historical run.** HyperBlur here used the fitted reconstruction. See the [AVX2 and NEON rerun](../cpu-dispatch) for the current default and the [earlier source revision](../../cpu/photos/dispatch#earlier-source-revision) for exact replay.

[Three CPU comparison](../../cpu/photos#three-cpu-comparison) · [Timings and fidelity](summary.csv) · [Paired ratios and intervals](pairs.csv) · [Record definitions](../cpu-native#reading-the-records)

Google Compute Engine in us-central1-a, T2A standard with four single-threaded vCPUs and 16 GiB RAM. Ampere Altra with Neoverse-N1 cores, Linux AArch64, Debian 13, Clang 19.1.7. The Release library and C example passed CTest. HyperBlur used its AArch64 NEON pixel kernels. The OpenCV wheel reported a NEON baseline and no IPP. The equivalent AMD and Intel wheels reported IPP. Runtime dispatch, machine memory systems, compilers and VM scheduling can all influence the ratios.

See the [source hashes](sources.sha256), [runtime settings](settings.json), [30 calibration images](cal.csv.gz), [300 held-out images](test.csv.gz), [15 single-worker repeats](solo.csv.gz) and [width probes](edges.csv.gz). See the [protocol](../../cpu/photos#measurement-protocol) for the accuracy rules and inputs.

## Reproducing the one enlarged input

An untimed check of all 330 sources found a single different Q95 byte stream on Arm. DIV2K 0437 at manifest index 15 was the only source requiring bicubic enlargement. It belongs to calibration. All 300 held-out crops naturally matched the [original hashes](../cpu-photos/manifest.csv).

For this one image we transferred the x86-generated Q95 stream, checked its SHA-256 and the original PNG digest and then used the normal timed path, including full Arm JPEG decode. All other inputs use the unchanged generator. No score or timestamp is imported. No image data is checked into this repository.

Use the [same pinned environment and build](../../cpu/photos#replay-the-native-study) on each machine. Export the single canonical JPEG on x86, transfer that public benchmark input privately to the Arm machine and replace the ordinary study command there with the wrapper below. The wrapper relies on the Linux fork default of Python 3.13.

```sh
# x86-64, with the local dataset path
d=benchmarks/cpu/photos
python "$d/arm_input.py" --export /path/to/DIV2K_train_HR.zip --jpeg "$work/0437.jpg"

# Arm, after copying 0437.jpg into this host's work directory
d=benchmarks/cpu/photos
python "$d/arm_input.py" --jpeg "$work/0437.jpg" --build "$work/build" \
  --archive /path/to/DIV2K_train_HR.zip --out "$work/results"
python "$d/report.py" --data "$work/results" --write
```

## Blender validation

Arm uses the same [pinned upstream loops](../../cpu/photos/blender), compiled locally. We checked the Arm adapter against the independently executable-validated [AMD build](../cpu-amd). [Arm probe records](probes.json.gz) store full-frame float hashes and sampled values. One of the ten full output hashes agreed exactly. Across the 10,240 sampled RGBA channel values, the largest absolute difference was 5.96e-8 on a normalized 0–1 scale. This is indirect validation on Arm. No official Arm Blender executable was timed or used for verification.

To recheck the archived results from the root, use standard Python, or add NumPy for the optional second invocation.

```sh
python3 benchmarks/cpu/photos/architectures.py
python3 benchmarks/cpu/photos/architectures.py --bootstrap --check-sources
```
