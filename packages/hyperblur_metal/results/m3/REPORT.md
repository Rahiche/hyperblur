# HyperBlur in Flutter

Apple M3 · 3 separate release launches · [Environment](environment.txt) · [Rendered comparison](preview.png)

## Native textures

Median / p95 in ms pooled across launches. Every method gets the same pan and full-size BGRA8 output at each step. Each launch warms up for 12 frames and measures 60 per method per case. The savings compare median GPU time against the faster of MPS and GPU Core Image in each case. Positive means less time for HyperBlur.

| Output | Strength | HyperBlur GPU | MPS GPU | CI GPU | Savings | Savings by run |
|---|---:|---:|---:|---:|---:|---|
| 1920×1080 | 16 | 0.438 / 0.596 | 0.469 / 0.811 | 0.897 / 1.303 | 6.6% | 9.9%, 5.4%, 7.8% |
| 1920×1080 | 32 | 0.400 / 0.418 | 0.448 / 0.473 | 0.910 / 0.958 | 10.6% | 10.8%, 10.0%, 11.2% |
| 1920×1080 | 64 | 0.399 / 0.429 | 0.434 / 0.466 | 0.974 / 1.024 | 8.1% | 8.4%, 7.4%, 8.9% |
| 3840×2160 | 16 | 1.677 / 1.805 | 1.909 / 2.021 | 3.473 / 3.937 | 12.1% | 12.2%, 11.9%, 12.3% |
| 3840×2160 | 32 | 2.574 / 3.442 | 3.393 / 4.896 | 5.624 / 6.847 | 24.1% | 24.1%, 17.9%, 17.1% |
| 3840×2160 | 64 | 2.423 / 3.366 | 3.093 / 3.772 | 5.623 / 6.985 | 21.7% | 13.0%, 23.5%, 22.7% |

### Dart request through texture notification

Wall duration in ms including the GPU work, dispatch and reply. Presentation, decoding and initial source upload are outside these measurements.

| Output | Strength | HyperBlur | MPS | CI |
|---|---:|---:|---:|---:|
| 1920×1080 | 16 | 0.810 / 1.008 | 0.886 / 1.389 | 1.516 / 2.003 |
| 1920×1080 | 32 | 0.774 / 0.801 | 0.855 / 1.153 | 1.540 / 1.680 |
| 1920×1080 | 64 | 0.778 / 0.840 | 0.853 / 1.049 | 1.623 / 1.796 |
| 3840×2160 | 16 | 2.048 / 2.442 | 2.614 / 3.037 | 4.542 / 5.290 |
| 3840×2160 | 32 | 3.490 / 4.846 | 4.537 / 6.300 | 8.822 / 10.514 |
| 3840×2160 | 64 | 3.437 / 4.677 | 4.117 / 5.545 | 8.749 / 10.298 |

Median one-time setup from a decoded Flutter image through the first rendered texture, with the Metal engine already initialized, took 9.29 ms at 1920×1080 and 29.74 ms at 3840×2160.

## Flutter canvas

Separate wall-clock experiment. Each method alternates two photos and creates a full-size output, followed by a dependent one-pixel readback. Each launch includes 8 warmups and 40 frames per condition. The test includes Dart recording and synchronization. It excludes child capture, display and texture delivery. The numbers below cannot be compared directly to either table above.

The engine sigma is adjusted until the measured 10–90% edge widths match within 3.5%. Calibration values below come from the last launch. Both timings show median / p95 in ms.

| Output | Strength | Engine sigma | Widths shader / engine (px) | Shader | ImageFilter.blur |
|---|---:|---:|---:|---:|---:|
| 1920×1080 | 16 | 19.25 | 41.33 / 42.00 | 1.297 / 1.424 | 0.921 / 1.572 |
| 1920×1080 | 32 | 40.62 | 82.00 / 82.50 | 1.281 / 1.436 | 0.888 / 0.991 |
| 1920×1080 | 64 | 110.72 | 164.00 / 162.00 | 1.271 / 1.416 | 0.895 / 0.986 |
| 3840×2160 | 16 | 19.25 | 41.33 / 42.00 | 2.978 / 3.650 | 2.742 / 3.371 |
| 3840×2160 | 32 | 40.62 | 82.00 / 82.50 | 3.047 / 3.717 | 2.646 / 3.185 |
| 3840×2160 | 64 | 110.72 | 164.00 / 162.00 | 3.064 / 4.182 | 2.772 / 3.588 |

## Validation

All launches passed the hard checks for edge spread on odd-sized inputs, changed offsets, premultiplied color at the borders and moving stripe patterns. See each log for widths, extrema and all frame times. Study details are in the [package notes](../../README.md).

[run-217](run-217.txt) · [run-419](run-419.txt) · [run-983](run-983.txt)
