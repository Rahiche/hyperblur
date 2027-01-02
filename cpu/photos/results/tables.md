# Speed and fidelity

Each cell pairs median milliseconds with median PSNR in dB. Ratios are median per-image time ratios. Above 1× favors HyperBlur. Only a green “yes” passes the quality checks in both calibration and evaluation. “Held only” passed evaluation alone. Comparisons labeled “no” show the price of a quality difference. All methods use one CPU thread. The main experiment had four requests in flight.

The names h and f indicate dense HyperBlur with 3σ and 4σ support. The number is the grid step. o calls the original project directly. b uses Blender 5.4 CPU loops. OpenCV q preserves float precision through enlargement, c and m use direct or repeated area reduction, l enlarges with padding, r runs three-channel JPEG, and v enlarges float without padding. For JPEG the first number indicates the decoder divisor. See METHODS.md for details and comparisons.csv for confidence intervals and quality sensitivity.

## Fine HyperBlur vs fastest calibration match on decoded bytes

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f4 | 7.56 / 58.83 | q4 | 9.75 / 58.81 | 1.29× | yes | b | 55.27 / 58.84 | 7.32× | yes |
| 32 | f8 | 3.00 / 58.82 | q8 | 7.70 / 58.78 | 2.54× | yes | b | 50.69 / 58.83 | 16.76× | yes |
| 48 | f8 | 3.58 / 58.86 | q16 | 7.33 / 58.43 | 2.06× | yes | b | 49.29 / 58.68 | 13.72× | yes |
| 64 | f16 | 1.77 / 58.80 | q16 | 7.34 / 58.74 | 4.08× | yes | b | 49.29 / 58.80 | 27.62× | yes |
| 96 | f16 | 1.92 / 58.85 | q16 | 7.44 / 58.87 | 3.82× | yes | b | 48.97 / 58.57 | 25.42× | yes |

## Fine HyperBlur vs fastest calibration match on full-decode JPEG

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f1.4 | 20.23 / 50.68 | q1.8 | 20.88 / 50.36 | 1.02× | yes | b1 | 68.39 / 50.68 | 3.36× | yes |
| 32 | f1.8 | 15.75 / 51.15 | q1.8 | 20.88 / 51.13 | 1.32× | yes | b1 | 63.81 / 51.14 | 4.03× | yes |
| 48 | f1.8 | 16.35 / 51.30 | q1.16 | 20.30 / 51.21 | 1.24× | yes | b1 | 62.18 / 51.25 | 3.81× | yes |
| 64 | f1.16 | 14.54 / 51.39 | q1.16 | 20.54 / 51.38 | 1.42× | yes | b1 | 62.13 / 51.39 | 4.26× | yes |
| 96 | f1.16 | 14.56 / 51.52 | q1.16 | 20.38 / 51.52 | 1.40× | yes | b1 | 61.89 / 51.46 | 4.25× | yes |

## Matched-grid controls on decoded bytes

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f4 | 7.56 / 58.83 | q4 | 9.75 / 58.81 | 1.29× | yes | b | 55.27 / 58.84 | 7.32× | yes |
| 32 | f8 | 3.00 / 58.82 | q8 | 7.70 / 58.78 | 2.54× | yes | b | 50.69 / 58.83 | 16.76× | yes |
| 48 | f8 | 3.58 / 58.86 | q8 | 7.93 / 58.88 | 2.23× | yes | b | 49.29 / 58.68 | 13.72× | yes |
| 64 | f16 | 1.77 / 58.80 | q16 | 7.34 / 58.74 | 4.08× | yes | b | 49.29 / 58.80 | 27.62× | yes |
| 96 | f16 | 1.92 / 58.85 | q16 | 7.44 / 58.87 | 3.82× | yes | b | 48.97 / 58.57 | 25.42× | yes |

## Fastest calibrated HyperBlur near Blender on decoded bytes

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h4 | 6.45 / 58.37 | q4 | 9.75 / 58.81 | 1.51× | yes | b | 55.27 / 58.84 | 8.55× | yes |
| 32 | f8 | 3.00 / 58.82 | q8 | 7.70 / 58.78 | 2.54× | yes | b | 50.69 / 58.83 | 16.76× | yes |
| 48 | h16 | 1.65 / 58.28 | q16 | 7.33 / 58.43 | 4.38× | yes | b | 49.29 / 58.68 | 29.69× | yes |
| 64 | f16 | 1.77 / 58.80 | q16 | 7.34 / 58.74 | 4.08× | yes | b | 49.29 / 58.80 | 27.62× | yes |
| 96 | h32 | 1.55 / 58.19 | q32 | 7.56 / 58.32 | 4.81× | yes | b | 48.97 / 58.57 | 31.42× | yes |

## Original-grid family vs closest OpenCV on decoded bytes

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8 | 2.31 / 57.73 | q8 | 7.65 / 57.43 | 3.27× | yes | b | 55.27 / 58.84 | 23.70× | no |
| 32 | h16 | 1.59 / 57.38 | l8 | 5.07 / 56.78 | 3.16× | no | b | 50.69 / 58.83 | 31.61× | no |
| 48 | h16 | 1.65 / 58.28 | q16 | 7.33 / 58.43 | 4.38× | yes | b | 49.29 / 58.68 | 29.69× | yes |
| 64 | h32 | 1.53 / 57.01 | l16 | 4.37 / 56.65 | 2.84× | yes | b | 49.29 / 58.80 | 31.94× | no |
| 96 | h32 | 1.55 / 58.19 | q32 | 7.56 / 58.32 | 4.81× | yes | b | 48.97 / 58.57 | 31.42× | yes |

## Original-grid family vs fastest OpenCV on decoded bytes

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8 | 2.31 / 57.73 | m8 | 2.76 / 53.02 | 1.19× | no | b | 55.27 / 58.84 | 23.70× | no |
| 32 | h16 | 1.59 / 57.38 | m16 | 2.49 / 51.37 | 1.55× | no | b | 50.69 / 58.83 | 31.61× | no |
| 48 | h16 | 1.65 / 58.28 | m16 | 2.52 / 52.78 | 1.52× | no | b | 49.29 / 58.68 | 29.69× | yes |
| 64 | h32 | 1.53 / 57.01 | m32 | 2.40 / 49.72 | 1.55× | no | b | 49.29 / 58.80 | 31.94× | no |
| 96 | h32 | 1.55 / 58.19 | m32 | 2.42 / 51.38 | 1.55× | no | b | 48.97 / 58.57 | 31.42× | yes |

## Original-grid family on float pixels

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8 | 4.51 / 64.08 | l8 | 9.76 / 62.96 | 2.13× | no | b | 37.95 / 76.51 | 8.33× | no |
| 32 | h16 | 4.06 / 62.68 | c8 | 5.66 / 62.98 | 1.39× | no | b | 33.26 / 75.38 | 8.18× | no |
| 48 | h16 | 4.10 / 67.22 | c8 | 5.91 / 66.11 | 1.45× | no | b | 31.68 / 71.36 | 7.71× | no |
| 64 | h32 | 4.68 / 61.56 | l32 | 10.73 / 60.62 | 2.32× | no | b | 31.79 / 74.35 | 6.76× | no |
| 96 | h32 | 4.58 / 66.57 | l32 | 10.80 / 67.58 | 2.36× | no | b | 31.47 / 69.72 | 6.84× | no |

## Calibrated HyperBlur on float pixels

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f4 | 9.12 / 79.87 | c2 | 21.73 / 75.88 | 2.36× | no | b | 37.95 / 76.51 | 4.16× | no |
| 32 | f8 | 5.25 / 78.32 | l8 | 10.09 / 74.55 | 1.90× | no | b | 33.26 / 75.38 | 6.30× | no |
| 48 | f16 | 4.16 / 72.28 | c4 | 12.16 / 74.16 | 2.88× | no | b | 31.68 / 71.36 | 7.60× | no |
| 64 | f16 | 4.29 / 76.84 | l16 | 10.08 / 73.32 | 2.34× | no | b | 31.79 / 74.35 | 7.39× | no |
| 96 | f16 | 4.40 / 82.56 | l16 | 10.25 / 79.81 | 2.30× | no | b | 31.47 / 69.72 | 7.11× | no |

## Full-decode JPEG with the finer grid

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f1.4 | 20.23 / 50.68 | q1.4 | 22.79 / 50.68 | 1.11× | yes | b1 | 68.39 / 50.68 | 3.36× | yes |
| 32 | f1.8 | 15.75 / 51.15 | q1.8 | 20.88 / 51.13 | 1.32× | yes | b1 | 63.81 / 51.14 | 4.03× | yes |
| 48 | f1.8 | 16.35 / 51.30 | q1.8 | 20.92 / 51.32 | 1.28× | yes | b1 | 62.18 / 51.25 | 3.81× | yes |
| 64 | f1.16 | 14.54 / 51.39 | q1.16 | 20.54 / 51.38 | 1.42× | yes | b1 | 62.13 / 51.39 | 4.26× | yes |
| 96 | f1.16 | 14.56 / 51.52 | q1.16 | 20.38 / 51.52 | 1.40× | yes | b1 | 61.89 / 51.46 | 4.25× | yes |

## Full-decode JPEG with the original-grid family

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h1.8 | 15.12 / 50.44 | q1.8 | 20.88 / 50.36 | 1.38× | yes | b1 | 68.39 / 50.68 | 4.51× | yes |
| 32 | h1.16 | 14.23 / 50.86 | q1.8 | 20.88 / 51.13 | 1.45× | yes | b1 | 63.81 / 51.14 | 4.45× | yes |
| 48 | h1.16 | 14.35 / 51.18 | q1.16 | 20.30 / 51.21 | 1.42× | yes | b1 | 62.18 / 51.25 | 4.33× | yes |
| 64 | h1.32 | 14.23 / 51.01 | q1.16 | 20.54 / 51.38 | 1.44× | yes | b1 | 62.13 / 51.39 | 4.35× | yes |
| 96 | h1.32 | 14.13 / 51.38 | q1.16 | 20.38 / 51.52 | 1.44× | yes | b1 | 61.89 / 51.46 | 4.37× | yes |

## Full-decode JPEG vs fastest OpenCV

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h1.8 | 15.12 / 50.44 | r1.8 | 14.89 / 49.46 | 0.98× | no | b1 | 68.39 / 50.68 | 4.51× | yes |
| 32 | h1.16 | 14.23 / 50.86 | m1.16 | 15.23 / 48.74 | 1.06× | no | b1 | 63.81 / 51.14 | 4.45× | yes |
| 48 | h1.16 | 14.35 / 51.18 | r1.16 | 14.20 / 50.17 | 0.99× | no | b1 | 62.18 / 51.25 | 4.33× | yes |
| 64 | h1.32 | 14.23 / 51.01 | r1.16 | 14.26 / 50.53 | 1.01× | no | b1 | 62.13 / 51.39 | 4.35× | yes |
| 96 | h1.32 | 14.13 / 51.38 | r1.32 | 13.89 / 49.90 | 0.99× | no | b1 | 61.89 / 51.46 | 4.37× | yes |

## One-eighth JPEG decode vs closest OpenCV

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8.8 | 10.56 / 46.47 | q8.8 | 14.08 / 46.47 | 1.34× | yes | — | — | — | — |
| 32 | h8.16 | 9.53 / 46.90 | r8.8 | 9.91 / 46.71 | 1.04× | yes | — | — | — | — |
| 48 | h8.16 | 9.56 / 47.08 | r8.8 | 9.96 / 46.87 | 1.04× | yes | — | — | — | — |
| 64 | h8.32 | 9.18 / 46.95 | r8.8 | 10.14 / 46.92 | 1.11× | yes | — | — | — | — |
| 96 | h8.32 | 9.17 / 47.02 | r8.16 | 9.50 / 46.74 | 1.04× | yes | — | — | — | — |

## One-eighth JPEG decode vs fastest OpenCV

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8.8 | 10.56 / 46.47 | r8.8 | 9.88 / 45.89 | 0.93× | no | — | — | — | — |
| 32 | h8.16 | 9.53 / 46.90 | r8.8 | 9.91 / 46.71 | 1.04× | yes | — | — | — | — |
| 48 | h8.16 | 9.56 / 47.08 | r8.16 | 9.46 / 46.50 | 0.99× | no | — | — | — | — |
| 64 | h8.32 | 9.18 / 46.95 | r8.32 | 9.36 / 45.52 | 1.03× | no | — | — | — | — |
| 96 | h8.32 | 9.17 / 47.02 | r8.32 | 9.41 / 46.10 | 1.02× | no | — | — | — | — |

## Native conversion control on decoded bytes, 60 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f4 | 7.43 / 58.83 | q4 | 9.33 / 58.83 | 1.26× | yes | b | 42.00 / 58.85 | 5.64× | yes |
| 32 | f8 | 2.96 / 58.83 | q8 | 7.47 / 58.79 | 2.51× | yes | b | 37.67 / 58.84 | 12.67× | yes |
| 48 | f8 | 3.48 / 58.86 | q8 | 7.61 / 58.88 | 2.17× | yes | b | 35.93 / 58.72 | 10.27× | yes |
| 64 | f16 | 1.72 / 58.82 | q16 | 6.92 / 58.76 | 4.05× | yes | b | 36.09 / 58.82 | 21.02× | yes |
| 96 | f16 | 1.88 / 58.86 | q16 | 7.13 / 58.87 | 3.76× | yes | b | 35.70 / 58.62 | 19.01× | yes |

## Native conversion control on full-decode JPEG, 60 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f1.4 | 19.65 / 50.67 | q1.4 | 21.71 / 50.67 | 1.10× | yes | b1 | 54.39 / 50.67 | 2.79× | yes |
| 32 | f1.8 | 14.83 / 51.13 | q1.8 | 19.53 / 51.11 | 1.32× | yes | b1 | 49.54 / 51.12 | 3.36× | yes |
| 48 | f1.8 | 15.32 / 51.29 | q1.8 | 19.87 / 51.30 | 1.28× | yes | b1 | 48.32 / 51.24 | 3.16× | yes |
| 64 | f1.16 | 13.61 / 51.38 | q1.16 | 18.88 / 51.37 | 1.40× | yes | b1 | 48.17 / 51.37 | 3.55× | yes |
| 96 | f1.16 | 13.69 / 51.52 | q1.16 | 19.06 / 51.52 | 1.40× | yes | b1 | 48.26 / 51.49 | 3.56× | yes |

## Direct project pipeline and native conversion, 60 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 64 | o | 1.44 / 57.13 | — | — | — | — | b | 36.09 / 58.82 | 25.00× | no |

## One worker on decoded bytes, 15 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f4 | 7.38 / 58.84 | q4 | 9.26 / 58.82 | 1.25× | yes | b | 54.15 / 58.84 | 7.31× | yes |
| 64 | f16 | 1.73 / 58.83 | q16 | 7.09 / 58.76 | 4.10× | yes | b | 48.37 / 58.82 | 28.04× | yes |

## One worker on full-decode JPEG, 15 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | f1.4 | 19.88 / 50.74 | q1.4 | 21.69 / 50.74 | 1.09× | yes | b1 | 66.50 / 50.74 | 3.35× | yes |
| 64 | f1.16 | 13.60 / 51.45 | q1.16 | 19.12 / 51.40 | 1.40× | yes | b1 | 60.67 / 51.41 | 4.50× | yes |

## One worker on reduced JPEG, 15 images

| σ | HB | ms / dB | CV | ms / dB | CV÷HB | Match | Blender | ms / dB | B÷HB | Match |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 16 | h8.8 | 10.23 / 47.37 | r8.8 | 9.62 / 46.69 | 0.94× | no | — | — | — | — |
| 64 | h8.32 | 8.77 / 47.59 | r8.32 | 9.06 / 46.04 | 1.04× | no | — | — | — | — |
