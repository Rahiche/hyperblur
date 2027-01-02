# Four responses for a spatially varying blur

**M1 iPad Pro measurements · 1 January 2027**

A designer can ask for more or less blur at each point after the image has already been filtered. How much information must be kept per point to support all those choices? For this 19 × 19, four-residue family and a tolerance of two brightness codes, **four real responses suffice, and any continuous encoder needs at least four**. This statement and the finite-precision upper bounds below describe a specified mathematical model. The implementation experiments ask separately when storing fewer fields pays off.

### What changes on the iPad

We compared four fields using a signed mixture with six fields using two adjacent reads and 13-bit interpolation. Both reuse the same horizontal input taps. At 1080p with a 1040 × 585 grid, the four-field method cut median full-pipeline GPU time by **17.3%**. It won all 96 paired comparisons there. Each FP32 field array shrank from **58.78 to 39.19 MiB** with a matching reduction in horizontal scratch. A fixed 2,064-byte coefficient table is added. This saves one third of the field and scratch capacity. The source and output costs remain.

| Output | Grid width | Six, ms | Four, ms | Time saved by four | Paired median saving, ms |
|---|---:|---:|---:|---:|---:|
| 1080p | 480 | 2.017 | 2.105 | −4.4% | −0.089 |
| 1080p | 1040 | 5.376 | 4.444 | 17.3% | 0.932 |
| 1080p | 1200 | 6.855 | 5.540 | 19.2% | 1.316 |
| 1080p | 1360 | 8.638 | 6.942 | 19.6% | 1.698 |
| 4K | 120 | 4.454 | 5.848 | −31.3% | −1.394 |
| 4K | 480 | 5.302 | 6.446 | −21.6% | −1.144 |
| 4K | 1040 | 8.677 | 8.792 | −1.3% | −0.118 |

Fewer images lower construction cost on the grid. Four texture lookups per output pixel cost more than two. At small grid sizes the six-field path wins. At 1080p and grid 1040 the bootstrap interval for the paired saving was 0.931–0.934 ms under these repeated conditions. Across devices the uncertainty is unknown. [All medians and p95s](timing_summary.csv) · [Paired comparisons](contrasts.csv)

### What reaches the display

With a 1360 × 765 grid, the live app includes a draw to the screen. Different queue policies change scheduling. The following are actual presentation rates on this iPad Pro. The repeat values include all long intervals.

| In flight | Order | Six, fps | Four, fps | Long gaps, six / four |
|---|---|---:|---:|---:|
| Three | [6–4–4–6](../Live/Pad/bankA/summary.csv) | 106.69 | 119.93 | 132 / 0 |
| Three | [4–6–6–4](../Live/Pad/bankB/summary.csv) | 108.01 | 119.23 | 119 / 7 |
| One | [6–4–4–6](../Live/Pad/bankC/summary.csv) | 59.97 | 118.13 | 598 / 18 |

The one-slot setting takes the newest pose only if the previous command has completed. A miss can cost most of a refresh period. The one-slot clip covers the first 2.5 seconds per mode and was reconstructed after measurement at 8× slow motion from displayed timestamps. The chart and the table cover different durations. Switch between **6 fields** and **4 fields** in Level Probe on the iPad. Use **3 frames** to see the buffered experiment. The original [12-bit versus 13-bit demonstration](../Motion.html) is a separate app.

### A prediction that could be wrong

We fitted a straight line to paired savings as a function of grid area divided by output area on the four 1080p settings. The sign predicts four fields above a grid-to-output **width ratio of 0.2777**. The [local plan](prediction.md) was fixed before collecting fourteen more settings. We had already seen the first 4K tests. The [hash](prediction.sha256) checks file consistency and provides no independent timestamp.

The rule picked the faster paired median in **13 of 14** cases. The wrong choice at 2560 × 1440, grid 720, cost 0.0169 ms. At 4K, grid 1088, the pooled win was only 0.0011 ms and the two orders disagreed. The mean cost above the observed better option, weighting settings equally, was 0.0012 ms with the rule, 0.1181 always using four and 0.2537 always using six. A sensitivity check after the fact found 12 of 12 correct outside a ±0.02 ms band. No thresholds were tuned on those fourteen measurements. These settings share hardware, images and code. They are correlated tests. Recalibrate for other hardware, pixel formats and samplers.

[All predictions and errors](holdout.csv) · [Split by order](orders.csv) · [Check calibration](recheck.py)

### Fair comparisons changed the conclusion

At 1080p and grid 1040, comparing an optimized four-field build to the unspecialized six-field implementation would suggest a 31.3% reduction. Sharing the same tap reads with six fields narrows this to 17.3%. Horizontal sharing alone saved 17.6%, 16.9% and 13.3% for seven, six and four fields respectively. Rebuilding halo rows in threadgroup memory removed a scratch array but cost 4.9% and 5.7% relative to separate unshared passes for four and six. The separate precision control found less than 0.1% median change from changing bits alone at a fixed level count. The threshold matters because it permits a different number of fields under the adjacent-read contract.

These first experiments contain 34,304 timed GPU commands including construction-only runs and 708 RGB frame comparisons including repeats. Matching implementations with shared reads or tiled storage reproduced the corresponding original bytes on the checked poses. Four and six differed by at most one RGB code on those output frames. They can differ more on other inputs. Both photographs, repeated poses and nearly identical output samples cannot establish visual quality over all content.
