# Archived CPU photo records

[Protocol, results and replay instructions](../../cpu/photos) · [Verify from the raw data](../../cpu/photos/verify.py)

These measurements are from the higher-accuracy prototype, before packaging the [native CPU library](../../../native/cpu). They cover 330 distinct DIV2K sources. No image data or binaries are included. The CSVs use LF line endings. The four raw measurement files and step data are gzip-compressed.

| Files | Contents |
|---|---|
| [headline.csv](headline.csv) | The 20 reported paired comparisons with quality gates, speed, wins and confidence limits |
| [manifest.csv](manifest.csv) | Source ID, original size, rotation, crop, split and SHA-256 of the source PNG and Q95 input JPEG |
| [cal.csv.gz](cal.csv.gz), [test.csv.gz](test.csv.gz) | 8,010 records on the 30 calibration photos and 37,500 records on the 300 held-out photos |
| [solo.csv.gz](solo.csv.gz), [balanced.csv.gz](balanced.csv.gz) | A 15-image one-worker control and a 60-image native conversion control including a direct call to the original σ64 prototype |
| [edges.csv.gz](edges.csv.gz) | Eight step positions with horizontal and vertical effective sigma estimates |
| [validated.json](validated.json), [referencecheck.csv](referencecheck.csv) | Blender 5.4 alpha pixel checks and independent Gaussian verification |
| [selection.json](selection.json), [choices.csv](choices.csv) | Frozen evaluation settings and auxiliary choices for the broader calibration sweep |
| [test_summary.csv](test_summary.csv), [test_pairs.csv](test_pairs.csv) | Full evaluation summaries including unmatched cases. Also provided for the solo and balanced controls. |

Each stage's matching JSON file lists image indices, CPU affinity, repetition counts and methods. Rows are keyed by image index `i`, mode, sigma and name. Columns `t0`, `t1` and, for evaluation, `t2` are elapsed milliseconds. The median is `ms`. For JPEG paths, separate stage medians need not add to the median total. `p99` and `max` use absolute channel errors in 0–255 units. Paired speed is the median of time B divided by time A, and `db` is the median of PSNR A minus PSNR B. `match` uses the two-sided quality rule on that split. `a_pass` and `b_pass` are one-sided checks allowing improvements and do not imply equivalence.

## Names

In decoded modes a number is the working grid step in physical pixels. In JPEG mode the first number is the decode divisor and the number after the dot is the working step. For example `f1.16` uses full decode and a 16-pixel grid. The one-eighth paths operate at an adjusted input scale while preserving full-size output coordinates.

- `f` is dense HyperBlur with four-sigma support. The library follows f4, f8, f8, f16, f16 at σ16, 32, 48, 64 and 96 respectively. `h` uses three-sigma support. The `o` control calls the original project pipeline at σ64.
- `b` is the standalone Blender 5.4 CPU implementation. The byte and JPEG modes include the required conversions.
- OpenCV `q` preserves float precision through enlargement and includes the filtered border before cropping. `v` omits that border during enlargement. `c` uses single-step area reduction and the original data type, `m` repeated halving, `l` guarded enlargement at the original data type and `r` direct three-channel JPEG processing.
- The new runner runs full-size decoded and full-decode JPEG modes. It uses `hyperblur` for the library, `blender` for the optional CPU adapter, and the OpenCV letter and step for the active mode.
