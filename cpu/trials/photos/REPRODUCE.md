# Reproducing the comparison

The archive contains source code and measurements. Results are immutable inputs to the analysis instructions below. Run computation in a new scratch path. A local Linux x86-64 workstation is sufficient and no cloud account is required.

## Rebuild summary files from the archived rows

Use the top-level directory of the unzipped package. The shared module imports NumPy and OpenCV. No source images are needed for this step.

```bash
python3 -m venv /tmp/hb-analysis-env
source /tmp/hb-analysis-env/bin/activate
python -m pip install -r src/requirements.txt
root="$PWD"
work="$(mktemp -d)"
cp -R results/. "$work/"
cd "$work"
python "$root/src/integrity.py"
for stage in test solo balanced; do python "$root/src/score.py" "$stage"; done
python "$root/src/table.py"
```

Open results.html in the scratch directory. The test_summary and test_pairs files contain all tested configurations. The comparisons file contains the rows selected for the presentation. The thresholds are implemented in score.py. Timing ratios above one favor the first method. The paired dB difference is the first method's PSNR minus the second's.

## Repeat the experiment on Linux

The measured host used x86-64 with SSE4.1 or better, Debian, Clang and Python. See results/machine.txt and results/cv.txt for exact versions. Use a fresh directory with about 12 GB of free space. The script downloads the [public DIV2K training HR archive](https://data.vision.ee.ethz.ch/cvl/DIV2K/DIV2K_train_HR.zip) of about 3.53 GB and checks its SHA-256 before use. A locally available copy may be placed at div2k.zip. Data and intermediate reference files stay in the scratch directory.

```bash
# From the top level of the unzipped package on Debian with clang++, g++, curl, Python 3 and venv.
root="$PWD"
work="$(mktemp -d)"
cp -R src/. "$work/"
cd "$work"
python3 -m venv v
source v/bin/activate
python -m pip install --only-binary=:all: -r requirements.txt
bash run.sh "$root/results/selection.json"
```

With no path argument, run.sh reselects configurations on the calibration split using the current host's timing. The argument above freezes the exact comparison set and associated choices.csv presentation roles from Google Cloud. The local calibration choices are then stored separately as measured_choices.csv and measured_selection.json. Image generation and quality evaluation should be close across machines but floating-point and JPEG libraries can change rounded values. Timing differences can be substantial.

The test compiles separate shared libraries. build.sh regenerates cpu.inc from the pinned unmodified Blender source using extract.py. HyperBlur is compiled with floating-point contraction disabled for bit-exact checks. Results are tied to the recorded library versions and hardware. The analysis of the original run was performed locally after checksum-verified collection. The Blender check and the independent Gaussian audit are outside timed loops.

## Optional official Blender check

After building, run the following from the scratch directory with the required Linux graphics runtime libraries installed for background Blender. The original environment used Debian's libx11-6, libxfixes3, libxi6, libxrender1, libxkbcommon0, libxxf86vm1, libxrandr2, libxcursor1, libxinerama1, libsm6, libgl1, libegl1, libgomp1, libglib2.0-0, libdbus-1-3, libwayland-client0, libfontconfig1 and xz-utils.

```bash
bash validate.sh
```

The script uses the original daily Linux x64 Blender binary URL and SHA-256 in build.url and build.sha. The daily build may expire. Supply that same downloaded archive as blender.tar.xz or set BLENDER to the absolute path of a compatible 5.4 executable. A different Blender revision changes the validation target. The main filter experiment is independent of the external executable and uses the source included here.

## Finding the evidence

- manifest.csv links image index i to DIV2K ID, crop and input checksum. cal.json, test.json, solo.json and balanced.json contain exact method lists, indices, repeats and CPU affinity.
- edges.csv contains step widths converted to sigma estimates for all calibration settings. validated.json holds ten official Blender checks. hbcheck.txt and referencecheck.csv document exactness and independent reference checks.
- cal.csv, test.csv, solo.csv and balanced.csv hold one row per photo, mode, sigma and method. The columns t0, t1 and t2 are elapsed milliseconds, with two trials in calibration. The JPEG-only columns are per-stage medians.
- Each summary CSV contains median times, quality and width statistics. Paired CSVs contain speed ratios, win counts, dB differences, error-tail and edge metrics, match flags and, for evaluation, confidence limits. The comparisons and tables are summaries and do not substitute for the raw rows.
- Original HyperBlur code and license are blur_cpu.cpp, x86.hpp and LICENSE. The [pinned Blender source](https://github.com/blender/blender/blob/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc), extraction script and blender.cpp provide the standalone upstream CPU implementation. Its license is included in GPL-2.0-or-later.txt.

For the stricter per-image diagnostic, run sensitivity.py from the results directory using the same Python environment. sensitivity.csv counts pairs within each PSNR limit and simultaneously within 0.25 of a code value on the p99 and edge metrics. It reports separate subset timing only at 30 or more qualifying observations. The result is descriptive and never used to choose settings or replace the main all-image ratio.
