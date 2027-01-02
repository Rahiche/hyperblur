# What does grid symmetry cost in a blurred transition?

**Follow-up completed.** [Mixing midpoint and contrast](mixing/README.md) gives a one-cell equivariant four-field construction with a certified cap of 5.20495 codes at σ48. The split assumption below matters. [Independent local bounds](mixing/LOCAL.md) now reach 17.59028 universally and 21.84126 for an identical local rule. The figures below preserve the original comparison.

**Research lead.** For a changing bilinear blend of two fixed layers, neighboring cells share mask vertices. Grouping coefficients by those vertices gives a sharp worst-case error for a class of symmetric encoders. Alternating where static and dynamic coefficients live beats a lower bound for the corresponding one-cell shift-equivariant *split* encoders at every knot of HyperBlur's five-level phase-balanced bank. The restriction on splitting the data matters. [Derivation and scope](PROOF.md) · [Exact-arithmetic table](results/bounds.csv) · [Independent raster checks](results/witnesses.csv)

**Engineering decision.** Keep the existing path for now. Equal-bit packing beat discarding a coefficient on the attacks. Better rounding helped when later filtering stayed in floating point. With 8-bit intermediates almost all of that benefit disappeared. The CPU experiments gave no speed reason to switch.

## The question

[§7.24](../../../RESULTS.md#724-how-many-values-must-a-moving-blend-retain) caches the midpoint and four contrast integrals per cell. It rules out good four-number **independent cell** summaries. Can we share those numbers across the grid? This seemed more promising than repeating the CPU rematch, since the [newer Precise run](../../results/cpu-precision) already cleared both ImageJ settings on every evaluated photo. Producer-side averaging also has to resolve correlations where layers overlap. The blend here provides an exact target and lets us vary one assumption at a time.

Two opaque layers are fixed, and mask values at shared 32-pixel vertices change arbitrarily. The target is the exact mean of their bilinear blend per 32×32 cell followed by the **same** saved 23×23 filter as the candidate. All errors are scalar channel codes out of 255 before display. This isolates caching error. It does not measure total deviation from a full-resolution Gaussian. There is no history between frames.

## Mathematical result

A stronger mask distribution raises the earlier 7.5-code lower bound for four continuous, cell-local scalars to **12.75**. Move each contrast integral next to the other three multiplied by the same mask vertex. Keep their sum and two signed first differences. Omitting the fourth, mixed difference preserves every output row and column sum. Its residual after filtering depends on a mixed difference of the kernel.

| σ | Symmetric optimum | One-cell shift lower bound | Period-two quarter layout | Quincunx control |
|---:|---:|---:|---:|---:|
| 48 | 7.6450 | 6.4548 | **6.3715** | 7.7041 |
| 57.82 | 6.1311 | 4.8707 | 4.6274 | **3.2738** |
| 70.44 | 4.2925 | 3.5442 | 3.2207 | **2.1573** |
| 85.39 | 2.8927 | 2.5279 | 2.1696 | **1.4497** |
| 104 | 1.9219 | 1.7541 | 1.4415 | **0.9708** |

The first two columns allow three real contrast fields and separate midpoint information. Symmetry includes shifts by one cell and axial reflections acting linearly on the checkerboard components. The next lower bound drops reflection symmetry and assumes continuity. Both permit global access during setup and arbitrary decoding. The last two columns are attained worst cases for explicit four-real layouts. The quarter layout uses the midpoint slot at one site in four to store a mixed difference. It redistributes the displaced midpoint to neighbors. This exchanges spatial symmetry for a different allocation of the same four slots. It needs signed intermediates without clipping.

The 0.0833-code margin at σ48 is small. Ordinary cubic redistribution gives 6.6071 and misses the separation. Exact rational evaluation and 100 black/white raster witnesses agree within 4.5 × 10⁻¹⁵ code. The same quarter rule also separates the four- and seven-knot phase-balanced banks, but misses at the first two knots of the one-class Gaussian fit. The quincunx alternative reverses that failure at σ48. These are related filters. The optimum for unrestricted four-coordinate storage remains open.

## Attempts to disprove practical usefulness

1. On photos, generated facades and cards, the shared four-real method had 0.0130 pooled RMS against 0.0971 when dropping the cell-local mixed coefficient. On three patterns the ordering reversed, 0.2363 versus 0.1122. On attacks aimed at the new methods, packing the original five coefficients in 32 bits held peak error to 0.1691 while four 8-bit shared fields reached 7.6450. The attacks are asymmetric. [Raw rows](results/quality.csv)
2. At 32 bits per channel per cell we trained scalar quantizers on three synthetic pairs. On 12 new seeds, expected RMS for independent fair binary masks was 0.04146 for the vertex transform and 0.05470 for the cell Walsh transform. **Joint rounding reversed that ranking**, to 0.02804 and 0.02408 respectively. The cell transform can choose nearby codes whose errors cancel around shared vertices. We retained the stronger baseline. [Initial](results/replication.csv) · [Challenge](results/challenge.csv)
3. We froze the rules and tested two additional RGB pairs from existing Flutter 4K shader exports, city to peaks and city to tide. Only the bilinear mask animates. We used 32 poses, all five widths and 96×42 interior output sites. The pairs share a source. Each peak in the last two columns maximizes the residual over arbitrary masks or mask pairs separately for each channel and location. The script renders maximizing masks to check both values. [All 570 rows](results/holdout.csv)

| Cached format | Wipe RMS | RMS of error change | Worst mask | Worst jump |
|---|---:|---:|---:|---:|
| 32-bit cell Walsh, nearest on same codebook | 0.05788 | 0.04131 | 0.72333 | 1.02790 |
| 32-bit cell Walsh, optimize midpoint only | 0.04307 | 0.04131 | 0.52174 | 1.02790 |
| 32-bit cell Walsh, joint | **0.02440** | **0.02044** | **0.29694** | **0.53175** |
| 32-bit vertex, joint | 0.02643 | 0.02407 | 0.43116 | 0.81175 |
| 32-bit corners, joint | 0.05042 | 0.04870 | 0.86327 | 1.68615 |
| 40-bit corners, one UNORM rounding | 0.04480 | 0.01972 | 0.40068 | 0.47009 |
| 40-bit corners, signed zero-preserving, joint | 0.01744 | 0.01078 | 0.18905 | 0.24277 |

The joint Walsh method improved all six recorded measures against nearest on the same grid in 30/30 pair-channel-width cases. It lost two wipe RMS comparisons against joint vertex. Increased spatial accuracy over ordinary 40-bit storage came with higher pooled temporal error. The 32-bit formats save 20% of the raw statistic payload versus five bytes. At 120×68 the saving for three packed channels is 24,480 bytes, before tables, padding and scratch. Both full inputs remain resident for sharp display.

4. **Rounding downstream is decisive.** With identical five UNORM8 fields, byte-valued mask and float filtering, optimizing rounding reduced RMS from 0.04480 to 0.01724. Simulating 8-bit rounding after projection and each axis gave **0.31318 vs 0.31104**, temporal RMS 0.42348 vs 0.42354. Even perfect statistics gave 0.30943 and 0.42211. [Pipeline controls](results/pipeline.csv) start from exact statistics, excluding Flutter's initial row rounding, sampler arithmetic and device behavior. There is no perceptual evidence.
5. One M3 CPU, one channel, resident 120×68 grid, σ48. Median projection plus filtering was 68.14 µs for exact five floats, 68.93 for shared four, 70.45 for quarter and 77.16 for packed joint Walsh. The last method spent 16.76 µs on projection including unpacking. The Python prototype spent a median 53.6 ms per channel optimizing and packing the 32-bit Walsh cache for the render pairs, excluding input reduction. This is a setup cost. No mobile GPU, full-size draw or display was timed here. [Run summary](results/summary.txt) · [Methods and replay](METHODS.md)

## Comparison with existing techniques

Precomputing products and compressing transfer matrices are established. See [Sloan et al.](https://www.microsoft.com/en-us/research/publication/precomputed-radiance-transfer-real-time-rendering-dynamic-low-frequency-lighting-environments/), [clustered PCA](https://www.microsoft.com/en-us/research/publication/clustered-principal-components-precomputed-radiance-transfer/), [Ng et al.](https://graphics.stanford.edu/papers/allfreqmat/), [transfer textures](https://arxiv.org/abs/2203.12399) and [GILO code](https://github.com/SuikaSibyl/gilo). Product integrals for prefiltering and compositing have older precedents in [multiresolution painting](https://grail.cs.washington.edu/wp-content/uploads/2015/08/berman-1994-mpa.pdf) and [random-access vector graphics](https://hhoppe.com/ravg.pdf). [Adaptive polyphase upsampling](https://arxiv.org/abs/2105.04040) and [related code](https://github.com/achaman2/truly_shift_invariant_cnns) address shift behavior. [Smidt et al.](https://arxiv.org/abs/2007.02005) and [Lin et al.](https://arxiv.org/abs/2608.12010) address symmetry constraints. [Transform coding](https://web.stanford.edu/class/ee398a/handouts/papers/Goyal%20-%20Transform%20Coding.pdf) and [direct search for filtered error](https://pubmed.ncbi.nlm.nih.gov/26111393/) motivate the quantization controls. We inspected these for overlap, with no upstream benchmark comparisons.



**Update.** The [follow-up](mixing/README.md) answers the question about four freely mixed continuous fields. It gives a strictly better worst-case guarantee than the alternating quarter layout. The minimax error of the whole class remains open.
