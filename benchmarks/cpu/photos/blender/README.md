# Optional Blender 5.4 comparator

This directory is separately licensed under [GPL-2.0-or-later](GPL-2.0-or-later.txt).
The upstream code belongs to the Blender Authors. The CPU library neither builds
nor links these files. The comparison driver can also run without Blender.

Run `python3 build.py /path/to/scratch` here. This fetches the
[pinned source](https://github.com/blender/blender/blob/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc)
or accepts `--source path/to/downsampled_gaussian_blur.cc`. The script verifies
SHA-256 before generating cpu.inc outside the source tree. It needs Clang with
C++20. The output is a separate benchmark-only shared object.

The extractor removes GPU branches and adapts constructors, vectors and
comparisons. blender.cpp supplies a serial loop and contiguous host Result and
Context objects. Gaussian level selection, border handling, weights,
downsampling and reconstruction are the upstream CPU loops. The shim sets
radius to three times the physical sigma and leaves Extend Bounds off.

To check against an actual Blender 5.4 executable, change into the scratch
directory and run the following command. The background compositor writes
an EXR and validated.json. This operation is outside timing.

```sh
blender -b -t 1 --factory-startup --python-exit-code 9 --python validate_blender.py
```

The archived validation used Blender 5.4.0 alpha, Linux x64 build
`ae6115cbca7f`, with the same source-file digest. The maximum absolute
channel difference in ten checks was below 4.18e-7 on a normalized 0–1 scale.
The script accepts differences below 2e-5. Other builds may differ.

For the Arm portability check, generate [probes](probes.py) after the timed
run on each machine. This uses the ten synthetic inputs above and the same
isolated CPU adapter. Each record contains SHA-256 hashes of the full
float32 source and output and a 16 × 16 RGBA sample grid including the
image borders. Run this command from the repository root.

```sh
python benchmarks/cpu/photos/blender/probes.py "$work/build/blender/blender.so" \
  "$work/results/probes.json"
```

The [cross-check](../architectures.py) compares the archived Arm probe
records against AMD, whose adapter was separately checked against the
executable. A small sampled difference does not bound the maximum
difference on unsampled pixels.
