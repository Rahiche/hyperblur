# Pixel accuracy and throughput for HyperBlur Precise

**Measured result.** On one Intel Cascade Lake system, HyperBlur Precise ran 5.40×–7.26× as fast as ImageJ 1.54p at its standard accuracy setting, measured as median paired single-thread filtering speedups on decoded 1344×864 images at five wide blur strengths. Across 300 DIV2K photos at every strength, Precise matched or improved upon both tested ImageJ settings on all four per-image error measures against a common Gaussian reference.

[Original study and confidence intervals](../../../benchmarks/results/cpu-precision/README.md) · [Protocol](../../../benchmarks/cpu/photos/precision/README.md) · [Algorithm](../../../native/cpu/src/precision.cpp) · [Recomputed table](checked.csv)

## What the comparison says

The timing starts with decoded image pixels. Plans are reused and four independent workers execute one single-threaded request each. Both implementations used three measured trials per photo. Median speedup is the median of the 300 per-photo ratios at each strength. At strength 64 the medians were 13.47 ms for Precise and 90.59 ms for standard ImageJ. The paired speedup was 6.70×. The default throughput mode took 1.06 ms with a different accuracy tradeoff.

Precise interpolates the smooth Gaussian using eight weighted neighbors, keeps floating-point values until final rounding and rechecks ambiguous perimeter values in double precision. The faster default uses area means and linear reconstruction. For the tested wide radii they use different algorithms. Below 16 the library shares the direct path.

Full-frame PSNR, 99th-percentile absolute error, maximum absolute error and perimeter RMSE all passed at each of the 1,500 photo-strength pairs against each ImageJ setting. This does not mean every output byte is identical. Across 5,225,472,000 RGB values, 61,796 were more than half a byte from the reference and the maximum error was 0.5001061 byte. The quality difference compared with tighter ImageJ was very small. Perceptual superiority, all devices, HDR, arbitrary dimensions, codec performance and exact Gaussian reproduction remain outside this result.

The separate [default versus fitted study](../../../benchmarks/results/cpu-dispatch/README.md) includes JPEGs and three CPU types. It uses a different comparator and quality rule. Both paths used full JPEG decoding, conversion and full-size encoding, reducing the end-to-end speedup to 1.04–1.38×. For AMD at 64, the median stage times were 6.59 ms decode and conversion, 0.64 ms blur and 2.54 ms encode. The codecs do not automatically benefit from a faster blur.

## Verification

Run `python3 verify.py` in this directory. It reads the original test.csv.gz and full.csv.gz files, checks trial medians and all four full-frame metrics, and produces the table. This independently recalculates the archived results. A new CPU benchmark or fresh holdout set was not run. The evaluation set had already been used in the earlier study. Replication on fresh images and a second CPU architecture would test portability.
