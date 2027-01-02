# HyperBlur vs OpenCV and Blender Fast Gaussian

**At σ64 an experimental, higher-accuracy HyperBlur took 1.77 ms to blur 1.16 million decoded pixels. It was 4.08× faster than the fastest OpenCV candidate that matched its quality. With JPEG decoding and encoding included, the advantage was 1.42×.** Every one of the 300 evaluation images was faster in both comparisons, with each PSNR difference within 0.5 dB. The original HyperBlur grid was faster still, but missed Blender's quality at this radius.

[Full tables](../../photos/results/results.html) · [Headline measurements](../../photos/results/headline.csv) · [Methods](METHODS.md) · [Reproduction](REPRODUCE.md)

## Same decoded input and byte output

The table uses one fixed fine-grid HyperBlur family, with a grid step half the nominal value and four-sigma tap support. OpenCV gets the fastest candidate on the 30-image calibration split that met the paired quality rule for this variant. All displayed pairs passed again on the 300 separate evaluation images. Numbers here are median milliseconds for full-size, opaque four-channel byte inputs and outputs. Ratios are medians of paired times. They compare implementations in this harness.

| σ | HyperBlur | OpenCV | Blender CPU + conversion | vs OpenCV | vs Blender pipeline | PSNR within 0.5 dB of CV / Blender, out of 300 |
|---:|---:|---:|---:|---:|---:|---:|
|16|7.56|9.75|55.27|1.29×|7.32×|300 / 300|
|32|3.00|7.70|50.69|2.54×|16.76×|299 / 300|
|48|3.58|7.33|49.29|2.06×|13.72×|185 / 250|
|64|1.77|7.34|49.29|4.08×|27.62×|300 / 300|
|96|1.92|7.44|48.97|3.82×|25.42×|300 / 239|

**The clearest result is σ64.** HyperBlur, OpenCV and Blender respectively measured 58.80, 58.74 and 58.80 dB. Their median effective sigmas were 63.98, 64.18 and 63.98. The 99th-percentile channel errors were 0.54, 0.56 and 0.54 out of 255. Against OpenCV the paired speed ratio had a 95% photo-bootstrap interval of 4.04–4.14×. Even with a tighter 0.25 dB limit, 299 of 300 pairs passed the PSNR, edge and error-tail checks against OpenCV and all 300 passed against Blender.

A match means the absolute median paired PSNR gap is at most 0.5 dB, the 90th percentile of absolute differences is at most 1.5 dB, and the tail-error, edge and blur-width gates all pass. This measures similarity to a Gaussian target, with no human perceptual test. At σ48 the fastest qualifying OpenCV configuration was less accurate on many individual images. The tighter same-grid OpenCV comparison at σ48 was 2.23×, with all 300 pairs within 0.5 dB. The tables preserve both choices.

## What belongs to the algorithm

**Current project code.** At σ64 the original 32-pixel grid and six-tap radius scored 57.01 dB at 1.53 ms. Its output was byte-identical to the original dense C++ implementation on all 330 inputs. Directly calling the project pipeline on a 60-image control was within about 2% of the adapter in paired time. The original setting was 2.84× faster than the closest qualifying OpenCV implementation, at 56.65 dB. Only 121 of those pairs were within 0.5 dB, and only four of 300 were that close to Blender. The 4.08× result belongs to the experimental 16-pixel grid with a 16-tap radius, which restores about 1.8 dB for 0.24 ms more. All other sigmas are extensions of the project's fixed σ64 prototype.

**Blender timing depends on representation.** The isolated upstream Blender 5.4 CPU loops are FP32. The main byte harness uses OpenCV conversion around them. A faster native input conversion on 60 held-out photos reduced the observed σ64 ratio from 27.62× in the main experiment to 21.02× in the control. The native-conversion range across radii was 5.64–21.02×. These are byte-pipeline comparisons. For pure FP32 at σ64, Blender took 31.79 ms at 74.35 dB. HyperBlur's original-grid float extension took 4.68 ms at 61.56 dB and the fine float extension took 4.29 ms at 76.84 dB. The float pairs failed the two-sided quality match. A single equal-quality FP32 speedup would misrepresent those data.

## JPEG bytes in, JPEG bytes out

The same full-decode 1344 × 864 Q95 input was re-encoded at Q90 using OpenCV and libjpeg-turbo. Every value includes decoding, conversion, processing and encoding in memory.

| σ | Fine HyperBlur ms | Fastest matched CV ms | Blender pipeline ms | vs CV | vs Blender pipeline |
|---:|---:|---:|---:|---:|---:|
|16|20.23|20.88|68.39|1.02×|3.36×|
|32|15.75|20.88|63.81|1.32×|4.03×|
|48|16.35|20.30|62.18|1.24×|3.81×|
|64|14.54|20.54|62.13|1.42×|4.26×|
|96|14.56|20.38|61.89|1.40×|4.25×|

At σ64 the three outputs measured 51.39, 51.38 and 51.39 dB. The paired 95% interval vs OpenCV was 1.403–1.424×. Decoding and conversion took about 9.17 ms and encoding another 3.41 ms on the HyperBlur path. A cheaper OpenCV path took 14.26 ms at 50.53 dB and missed the quality target. A fast result depends on what fidelity the application needs.

**Reduced JPEG decoding is a separate trade-off.** At σ64 with one-eighth decoding, the nominal HyperBlur grid reached 9.18 ms at 46.95 dB versus 10.14 ms at 46.92 dB for matched three-channel OpenCV. The paired ratio was 1.109×, with a 95% interval of 1.104–1.115×. At σ32, 48 and 96 the matched ratios were about 1.04×. At σ16 HyperBlur took 10.56 ms, the high-accuracy OpenCV match took 14.08 ms, and a less accurate OpenCV path took 9.88 ms. Across all radii the fastest OpenCV settings could be near or ahead of HyperBlur by accepting larger errors.

## How far the evidence travels

Google Compute Engine n2-standard-8, Intel Cascade Lake Xeon at 2.80 GHz, Debian 13, Clang 19.1.7 and OpenCV 5.1.0.95 with Intel IPP. One thread per method, four independent pinned workers, shuffled order and three repetitions per photo. A one-worker control on 15 held-out images gave 4.10× vs OpenCV on decoded σ64 pixels and 1.40× for full JPEG. The main run contains 112,500 timed calls. The temporary instance and boot disk were deleted and their absence verified in [cleanup.json](../../photos/results/cleanup.json).

The corpus uses 330 distinct [DIV2K](https://data.vision.ee.ethz.ch/cvl/DIV2K/) sources, one frame per source, including one enlarged image. An independent FP64 Gaussian reference uses source-edge clamping and a spatially sampled output grid. The [pinned Blender source](https://github.com/blender/blender/blob/ce56d95856e49d8ca52185d63195406d96031b11/source/blender/compositor/algorithms/intern/downsampled_gaussian_blur.cc) was compiled with a serial host shim. Its maximum difference from the official 5.4 alpha executable was 4.18 × 10⁻⁷ on a 0–1 scale across ten checks. Application startup and graph scheduling were excluded. The independent reference check differed by at most 1.28 × 10⁻¹² code values. Results cover this implementation, image size, host, dispatch and data distribution. Real backend load, other processors, native OpenCV integration, larger images, HDR and GPU paths may change the rankings.
